/// Runs [task] for every item, at most [limit] at the same time.
Future<void> runLimited<T>(
    Iterable<T> items, int limit, Future<void> Function(T) task) async {
  final it = items.iterator;
  Future<void> worker() async {
    while (it.moveNext()) {
      await task(it.current);
    }
  }

  await Future.wait([for (var i = 0; i < limit; i++) worker()]);
}
