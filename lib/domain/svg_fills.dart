// The supplied Illustrator files use simple fill classes. flutter_svg does
// not interpret style elements, so resolve those classes before decoding.
String inlineSvgFills(String source) {
  final fills = <String, String>{};
  final styles = RegExp(r'<style\b[^>]*>([\s\S]*?)</style\s*>');
  for (final style in styles.allMatches(source)) {
    for (final rule in RegExp(
      r'\.([\w-]+)\s*\{([^}]+)\}',
    ).allMatches(style[1]!)) {
      final fill = RegExp(r'\bfill\s*:\s*([^;}]+)').firstMatch(rule[2]!);
      if (fill != null) fills[rule[1]!] = fill[1]!.trim();
    }
  }
  return source.replaceAll(styles, '').replaceAllMapped(
    RegExp(r'class\s*=\s*"([^"]+)"'),
    (match) {
      String? fill;
      for (final name in match[1]!.split(RegExp(r'\s+'))) {
        fill = fills[name] ?? fill;
      }
      return fill == null ? match[0]! : '${match[0]} fill="$fill"';
    },
  );
}
