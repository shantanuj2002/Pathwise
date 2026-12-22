/// 16 hex digits of a 64-bit FNV-1a style hash of [key]. No cryptographic
/// strength is needed: ids only have to be stable and distinct.
String stableHash(String key) {
  int fnv(String input, int seed) {
    var hash = seed;
    for (final unit in input.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }

  final high = fnv(key, 0x811C9DC5);
  final low = fnv(key.split('').reversed.join(), 0x811C9DC5 ^ 0x5bd1e995);
  String hex(int v) => v.toRadixString(16).padLeft(8, '0');
  return '${hex(high)}${hex(low)}';
}
