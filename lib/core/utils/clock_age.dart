/// True when [at] is more than [window] ago. A future time (the device clock
/// was set back) counts as old, or it would stay "recent" for hours.
bool olderThan(DateTime at, Duration window, {DateTime? now}) {
  final age = (now ?? DateTime.now()).difference(at);
  return age.isNegative || age > window;
}
