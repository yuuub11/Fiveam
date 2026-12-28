bool olderThan(DateTime at, Duration window, {DateTime? now}) {
  final age = (now ?? DateTime.now()).difference(at);
  return age.isNegative || age > window;
}
