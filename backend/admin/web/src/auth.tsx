import { createContext, useCallback, useContext, useMemo, useState } from 'react';
import { api, clearTokens, getAccessToken, setTokens } from './api/client';

interface Session {
  authed: boolean;
  loginSuccess(data: { access_token: string; refresh_token: string }): void;
  logout(): Promise<void>;
}

const SessionContext = createContext<Session>({ authed: false, loginSuccess: () => {}, logout: async () => {} });

export function SessionProvider({ children }: { children: React.ReactNode }) {
  const [authed, setAuthed] = useState<boolean>(() => !!getAccessToken());

  const loginSuccess = useCallback((data: { access_token: string; refresh_token: string }) => {
    setTokens(data.access_token, data.refresh_token);
    setAuthed(true);
  }, []);

  const logout = useCallback(async () => {
    const rt = localStorage.getItem('whimread_admin_rt');
    try {
      if (rt) await api('/auth/logout', { method: 'POST', body: JSON.stringify({ refresh_token: rt }) });
    } catch { /* 尽力而为 */ }
    clearTokens();
    setAuthed(false);
    window.location.hash = '#/login';
  }, []);

  const value = useMemo(() => ({ authed, loginSuccess, logout }), [authed, loginSuccess, logout]);
  return <SessionContext.Provider value={value}>{children}</SessionContext.Provider>;
}

export function useSession() {
  return useContext(SessionContext);
}
