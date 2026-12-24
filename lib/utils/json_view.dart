/// JSON seen without caring about what is missing: any wrong turn gives null
/// at the end instead of an exception on the way.
extension type const JsonView(Object? value) {
  JsonView operator [](Object key) {
    final Object? v = value;
    if (v is Map && key is String) return JsonView(v[key]);
    if (v is List && key is int) {
      final int i = key < 0 ? v.length + key : key;
      return JsonView(i >= 0 && i < v.length ? v[i] : null);
    }
    return const JsonView(null);
  }

  /// Follows "a.b.0.c".
  JsonView at(String path) {
    JsonView view = this;
    for (final String step in path.split('.')) {
      view = view[int.tryParse(step) ?? step];
    }
    return view;
  }

  bool get exists => value != null;
  String? get string => value is String ? value as String : null;
  int? get number => switch (value) {
        final num n => n.toInt(),
        final String s => int.tryParse(s),
        _ => null,
      };

  /// Its items, none if it is not a list.
  Iterable<JsonView> get items =>
      value is List ? (value as List).map(JsonView.new) : const [];

  /// The first item that has [key], seen from inside.
  JsonView first(String key) {
    for (final JsonView item in items) {
      if (item[key].exists) return item[key];
    }
    return const JsonView(null);
  }

  /// Every value kept under [key], however deep.
  Iterable<JsonView> all(String key) sync* {
    final Object? v = value;
    if (v is Map) {
      for (final MapEntry(key: name, value: child) in v.entries) {
        if (name == key) yield JsonView(child);
        yield* JsonView(child).all(key);
      }
    } else if (v is List) {
      for (final Object? child in v) {
        yield* JsonView(child).all(key);
      }
    }
  }
}
