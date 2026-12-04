import 'dart:ui';

class RemoteCursor {
  final int userId;
  final String name;
  final int offset;
  final Color color;

  const RemoteCursor({
    required this.userId,
    required this.name,
    required this.offset,
    required this.color,
  });
}
