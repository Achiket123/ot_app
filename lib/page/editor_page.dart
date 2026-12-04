import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:ot_app/widgets/remote_cursor_painter.dart';
import 'package:web_socket_client/web_socket_client.dart' as wsclient;
import 'package:ot_app/utils/remote_cursor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:http/http.dart' as http;
import 'package:ot_app/global/auth_singleton.dart';
import 'package:ot_app/utils/req_model.dart';

class EditorPage extends StatefulWidget {
  const EditorPage({
    super.key,
    required this.documentId,
    required this.userId,
    this.title,
  });

  final int documentId;
  final int userId;
  final String? title;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  static const Duration _cursorThrottleDuration = Duration(milliseconds: 150);
  static const List<Color> _cursorPalette = [
    Color(0xFFE53935),
    Color(0xFF1E88E5),
    Color(0xFF43A047),
    Color(0xFFFB8C00),
    Color(0xFF8E24AA),
    Color(0xFF00ACC1),
    Color(0xFFD81B60),
    Color(0xFF3949AB),
  ];

  int maxBufferLength = 4;
  Timer? _flushTimer;
  Timer? _cursorThrottleTimer;
  DateTime? _lastCursorSentAt;
  int? _pendingCursorOffset;
  int? _lastSentCursorOffset;

  StreamSubscription<DocChange>? _changeSubscription;
  StreamSubscription<dynamic>? _socketSubscription;
  final Document doc = Document();
  QuillController? _controller;
  final GlobalKey _editorKey = GlobalKey();
  final GlobalKey _overlayKey = GlobalKey();
  final FocusNode _editorFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final CursorRepaintNotifier _cursorRepaintNotifier = CursorRepaintNotifier();
  final Map<int, RemoteCursor> _remoteCursors = {};

  wsclient.WebSocket? socket;
  int baseVersion = 0;
  Delta _buffer = Delta();
  bool _awaitingAck = false;

  Color _colorForUser(int userId) {
    return _cursorPalette[userId.abs() % _cursorPalette.length];
  }

  RenderEditor? _findRenderEditor() {
    final root = _editorKey.currentContext?.findRenderObject();
    if (root == null) return null;
    RenderEditor? found;
    void visit(RenderObject object) {
      if (found != null) return;
      if (object is RenderEditor) {
        found = object;
        return;
      }
      object.visitChildren(visit);
    }

    visit(root);
    return found;
  }

  Future<void> _openConnection(int id) async {
    final client = http.Client();
    try {
      final ok = await RequestModel().ensureFreshAccessToken(client);
      if (!ok || !mounted) return;
    } finally {
      client.close();
    }

    final token = AuthSingleton().authToken;
    socket?.close();
    _socketSubscription?.cancel();

    socket = wsclient.WebSocket(
      Uri.parse(
        "${RequestModel.wsBaseUrl}/join-doc/$id?token=${Uri.encodeQueryComponent(token)}",
      ),
      headers: {"Authorization": "Bearer $token"},
    );
    _socketSubscription = socket?.messages.listen(
      _handleIncomingInformation,
      onDone: () {},
      onError: (d) {},
    );
  }

  void _operationHandlers() {
    _flushTimer = Timer.periodic(const Duration(milliseconds: 500), (timer) {
      if (_buffer.toJson().isNotEmpty && !_awaitingAck) {
        sendRemote(_buffer);
        _buffer = Delta();
      }
    });

    _changeSubscription = _controller?.changes.listen((d) {
      _scheduleCursorRepaint();
      if (d.source != ChangeSource.local) {
        return; // don't re-send remote changes
      }

      _buffer = _buffer.compose(d.change);
      if (_buffer.toJson().length > maxBufferLength && !_awaitingAck) {
        sendRemote(_buffer);
        _buffer = Delta();
      }
    });
  }

  void _scheduleCursorRepaint() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _cursorRepaintNotifier.notify();
      }
    });
  }

  void _onLocalSelectionChanged(TextSelection selection) {
    if (!selection.isValid || _controller == null) return;
    final maxOffset = max(0, _controller!.document.length - 1);
    final offset = selection.extentOffset.clamp(0, maxOffset);

    if (offset == _lastSentCursorOffset && _pendingCursorOffset == null) {
      return;
    }

    final now = DateTime.now();
    final lastSent = _lastCursorSentAt;
    if (lastSent == null ||
        now.difference(lastSent) >= _cursorThrottleDuration) {
      _cursorThrottleTimer?.cancel();
      _pendingCursorOffset = null;
      _sendCursorOffset(offset);
      return;
    }

    _pendingCursorOffset = offset;
    if (_cursorThrottleTimer == null || !_cursorThrottleTimer!.isActive) {
      final remaining = _cursorThrottleDuration - now.difference(lastSent);
      _cursorThrottleTimer = Timer(remaining, () {
        final pending = _pendingCursorOffset;
        _pendingCursorOffset = null;
        if (pending != null && mounted) {
          _sendCursorOffset(pending);
        }
      });
    }
  }

  void _sendCursorOffset(int offset) {
    _lastCursorSentAt = DateTime.now();
    _lastSentCursorOffset = offset;
    socket?.send(jsonEncode({"type": "cursor", "cursor": offset}));
  }

  void _loadDocument(String content) {
    final controller = _controller;
    if (controller == null) return;
    final delta = Delta();
    final len = controller.document.length; // includes the final newline
    if (len > 1) delta.delete(len - 1); // clear everything but the newline
    if (content.isNotEmpty) delta.insert(content);
    if (delta.toJson().isNotEmpty) {
      controller.document.compose(delta, ChangeSource.remote);
    }
    _scheduleCursorRepaint();
  }

  void sendRemote(Delta delta) {
    _awaitingAck = true;
    // print("SENDING");
    socket?.send(
      jsonEncode({
        "type": "op",
        "baseVersion": baseVersion,
        "data": delta.toJson(),
      }),
    );
  }

  void _handleIncomingInformation(dynamic message) {
    if (message is! String) return;
    final body = jsonDecode(message) as Map<String, dynamic>;
    switch (body["type"]) {
      case "error":
        _awaitingAck = false;
        if (body["error"] == "document not found") {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Document not found. Check the ID.")),
          );
          Navigator.of(context).pop();
          return;
        }
        _resync(); // local and server docs have diverged — reload
        return;
      case "init":
        baseVersion = (body["version"] as num).toInt();
        _loadDocument(body["content"] as String? ?? "");
        break;
      case "ack":
        baseVersion = (body["version"] as num).toInt();
        _awaitingAck = false;
        if (_buffer.toJson().isNotEmpty) {
          sendRemote(_buffer);
          _buffer = Delta();
        }
        break;
      case "op":
        baseVersion = (body["version"] as num).toInt();
        final ops = (body["data"] as List).map((e) {
          final map = Map<String, dynamic>.from(e as Map);
          map.removeWhere((key, value) => value == null);
          return map;
        }).toList();
        _controller?.document.compose(Delta.fromJson(ops), ChangeSource.remote);
        _scheduleCursorRepaint();
        break;
      case "cursor":
        final remoteUserId = (body["userId"] as num?)?.toInt();
        if (remoteUserId == null || remoteUserId == widget.userId) break;

        final isActive = body["active"] as bool? ?? true;
        final cursorOffset = (body["cursor"] as num?)?.toInt();
        if (!mounted) break;

        if (!isActive || cursorOffset == null) {
          setState(() {
            _remoteCursors.remove(remoteUserId);
          });
        } else {
          final rawName = (body["name"] as String?)?.trim();
          final displayName = (rawName != null && rawName.isNotEmpty)
              ? rawName
              : "User $remoteUserId";
          setState(() {
            _remoteCursors[remoteUserId] = RemoteCursor(
              userId: remoteUserId,
              name: displayName,
              offset: cursorOffset,
              color: _colorForUser(remoteUserId),
            );
          });
        }
        _scheduleCursorRepaint();
        break;
    }
  }

  void _resync() {
    _buffer = Delta();
    setState(() {
      _remoteCursors.clear();
    });
    _openConnection(
      widget.documentId,
    ); // reconnect -> fresh init -> doc reloads
  }

  void _copyDocumentId() {
    Clipboard.setData(ClipboardData(text: "${widget.documentId}"));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text("Document ID ${widget.documentId} copied")),
    );
  }

  @override
  void initState() {
    super.initState();
    _controller = QuillController(
      document: doc,
      selection: const TextSelection.collapsed(offset: 0),
      onSelectionChanged: _onLocalSelectionChanged,
    );
    _scrollController.addListener(_cursorRepaintNotifier.notify);
    _openConnection(widget.documentId);
    _operationHandlers();
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    _cursorThrottleTimer?.cancel();
    _changeSubscription?.cancel();
    _socketSubscription?.cancel();
    _scrollController.removeListener(_cursorRepaintNotifier.notify);
    _scrollController.dispose();
    _editorFocusNode.dispose();
    _cursorRepaintNotifier.dispose();
    _controller?.dispose();
    socket?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Row(
          children: [
            const Icon(Icons.description_outlined),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                (widget.title != null && widget.title!.trim().isNotEmpty)
                    ? widget.title!.trim()
                    : "Document ${widget.documentId}",
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.copy),
              tooltip: "Copy document ID",
              onPressed: _copyDocumentId,
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          QuillSimpleToolbar(
            controller: _controller!,
            config: const QuillSimpleToolbarConfig(),
          ),
          Expanded(
            child: Stack(
              children: [
                QuillEditor(
                  key: _editorKey,
                  controller: _controller!,
                  focusNode: _editorFocusNode,
                  scrollController: _scrollController,
                  config: const QuillEditorConfig(),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: ClipRect(
                      child: CustomPaint(
                        key: _overlayKey,
                        painter: RemoteCursorsPainter(
                          cursors: Map<int, RemoteCursor>.unmodifiable(
                            _remoteCursors,
                          ),
                          documentLength: _controller!.document.length,
                          findRenderEditor: _findRenderEditor,
                          overlayKey: _overlayKey,
                          repaint: _cursorRepaintNotifier,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
