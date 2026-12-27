/// 进程内稳定的自定义资源 ID 生成器。
///
/// Windows/部分 Android 设备的系统时钟粒度较粗，同一毫秒内连续创建会
/// 碰撞；时间戳 + 单调序号保证同一进程内唯一。
class CustomIdGenerator {
  CustomIdGenerator._();

  static int _sequence = 0;

  static String next(String prefix) {
    _sequence++;
    return '$prefix${DateTime.now().microsecondsSinceEpoch}_$_sequence';
  }
}
