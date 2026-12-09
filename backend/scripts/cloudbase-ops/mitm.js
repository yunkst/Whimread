// 临时调试:TLS MITM 代理,抓 CLI 发往云端点的完整请求(头+体),转发到真实服务器
const http = require("http");
const tls = require("tls");
const https = require("https");
const fs = require("fs");

const SRV_CERT = {
  key: fs.readFileSync(__dirname + "/srv.key"),
  cert: fs.readFileSync(__dirname + "/srv.pem"),
};
const LOG = fs.createWriteStream(__dirname + "/mitm.log", { flags: "a" });

function log(...parts) {
  const line = parts.join(" ") + "\n";
  LOG.write(line);
  process.stdout.write(line);
}

const srv = http.createServer((req, res) => {
  log("PLAIN", req.method, req.url);
  res.writeHead(500).end();
});

srv.on("connect", (req, clientSock, head) => {
  const [host, port] = req.url.split(":");
  if (!/tencentcloud(api)?\.com$/.test(host)) {
    // 不关心的域名:直接隧道放行
    const up = tls.connect({ host, port: Number(port) || 443, servername: host }, () => {
      clientSock.write("HTTP/1.1 200 Connection Established\r\n\r\n");
      if (head && head.length) up.write(head);
      up.pipe(clientSock);
      clientSock.pipe(up);
    });
    up.on("error", () => clientSock.destroy());
    return;
  }
  log("MITM-CONNECT", req.url);
  clientSock.write("HTTP/1.1 200 Connection Established\r\n\r\n");
  const tlsSock = new tls.TLSSocket(clientSock, {
    isServer: true,
    key: SRV_CERT.key,
    cert: SRV_CERT.cert,
  });
  let raw = Buffer.alloc(0);
  tlsSock.on("data", function onData(chunk) {
    raw = Buffer.concat([raw, chunk]);
    const idx = raw.indexOf("\r\n\r\n");
    if (idx === -1) return;
    const headStr = raw.slice(0, idx).toString("latin1");
    const lines = headStr.split("\r\n");
    const [method, pathStr] = lines[0].split(" ");
    const headers = {};
    for (let i = 1; i < lines.length; i++) {
      const c = lines[i].indexOf(":");
      headers[lines[i].slice(0, c).trim().toLowerCase()] = lines[i].slice(c + 1).trim();
    }
    const clen = Number(headers["content-length"] || 0);
    const total = idx + 4 + clen;
    if (raw.length < total) return;
    tlsSock.removeListener("data", onData);
    const body = raw.slice(idx + 4, total).toString("utf8");
    log("REQ", method, host + pathStr);
    log("HDRS", JSON.stringify(headers));
    log("BODY", body.slice(0, 4000));

    // 转发到真实服务器
    const fwd = https.request(
      { host, path: pathStr, method, headers: { ...headers, host } },
      (up) => {
        let respBuf = Buffer.alloc(0);
        up.on("data", (c) => (respBuf = Buffer.concat([respBuf, c])));
        up.on("end", () => {
          const headLines = [
            `HTTP/1.1 ${up.statusCode} ${up.statusMessage}`,
            ...Object.entries(up.headers).map(([k, v]) => `${k}: ${v}`),
            "",
            "",
          ].join("\r\n");
          log("RESP", up.statusCode, respBuf.toString("utf8").slice(0, 1500));
          try {
            tlsSock.write(Buffer.concat([Buffer.from(headLines, "latin1"), respBuf]));
            tlsSock.end();
          } catch (e) {}
        });
      }
    );
    fwd.on("error", (e) => {
      log("FWD-ERR", e.message);
      try { tlsSock.destroy(); } catch (err) {}
    });
    fwd.write(body);
    fwd.end();
  });
  tlsSock.on("error", () => {});
});

srv.listen(8888, "127.0.0.1", () => log("mitm proxy on 8888"));
setTimeout(() => process.exit(0), 30000);
