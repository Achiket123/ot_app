import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:http/http.dart' as http;
import 'package:ot_app/auth/auth_page.dart';
import 'package:ot_app/auth/auth_repo.dart';
import 'package:ot_app/global/auth_singleton.dart';
import 'package:ot_app/utils/req_model.dart';
import 'package:web_socket_client/web_socket_client.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    AuthSingleton().addListener(_handleAuthStatusChange);
  }

  @override
  void dispose() {
    AuthSingleton().removeListener(_handleAuthStatusChange);
    super.dispose();
  }

  void _handleAuthStatusChange(AuthStatus status) {
    if (status == AuthStatus.loggedOut) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _navigatorKey.currentState?.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AuthPage()),
          (route) => false,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        FlutterQuillLocalizations.delegate,
      ],
      title: 'OT Docs',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const _AuthStartupGate(),
    );
  }
}

class _AuthStartupGate extends StatefulWidget {
  const _AuthStartupGate();

  @override
  State<_AuthStartupGate> createState() => _AuthStartupGateState();
}

class _AuthStartupGateState extends State<_AuthStartupGate> {
  late final Future<bool> _sessionFuture;

  @override
  void initState() {
    super.initState();
    _sessionFuture = AuthSingleton().loadSession();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _sessionFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.data == true && AuthSingleton().currentUser != null) {
          return const HomePage();
        }
        return const AuthPage();
      },
    );
  }
}

// ---------------- Home page (Google Docs style start page) ----------------

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final TextEditingController _idController = TextEditingController();
  final http.Client _httpClient = http.Client();
  final RequestModel _requestModel = RequestModel();
  late final AuthRepo _authRepo = AuthRepo(client: _httpClient);
  bool _creating = false;
  bool _loggingOut = false;

  @override
  void dispose() {
    _idController.dispose();
    _httpClient.close();
    super.dispose();
  }

  void _openEditor(int id) {
    final user = AuthSingleton().currentUser;
    if (user == null) {
      AuthSingleton().clearSession();
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EditorPage(documentId: id, userId: user.ID),
      ),
    );
  }

  void _joinDocument() {
    final id = int.tryParse(_idController.text.trim());
    if (id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Enter a valid document ID")),
      );
      return;
    }
    _openEditor(id);
  }

  Future<void> _createDocument() async {
    setState(() => _creating = true);
    final (id, error) = await createNewDoc();
    if (!mounted) return;
    setState(() => _creating = false);
    if (id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error ?? "Could not create document. Is the server running?",
          ),
        ),
      );
      return;
    }
    _openEditor(id);
  }

  Future<(int?, String?)> createNewDoc() async {
    final (err, res) = await _requestModel.sendRequest<Map<String, dynamic>>(
      url: "${RequestModel.baseUrl}/new-doc",
      method: "POST",
      fromMap: (map) => map,
      body: const <String, dynamic>{},
      client: _httpClient,
      requiresAuth: true,
    );

    if (err != null) {
      return (null, err.toString());
    }

    final docId = res?.body?["id"];
    if (docId is num) {
      return (docId.toInt(), null);
    }
    return (null, "Invalid server response");
  }

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    try {
      await _authRepo.logout();
    } finally {
      if (mounted) {
        setState(() => _loggingOut = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final userName = AuthSingleton().currentUser?.name ?? "";

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: const Text("OT Docs"),
        actions: [
          if (userName.isNotEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  userName,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
            ),
          IconButton(
            icon: _loggingOut
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.logout),
            tooltip: "Logout",
            onPressed: _loggingOut ? null : _logout,
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Start a new document",
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                InkWell(
                  onTap: _creating ? null : _createDocument,
                  borderRadius: BorderRadius.circular(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 120,
                        height: 160,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: _creating
                            ? const Center(child: CircularProgressIndicator())
                            : const Icon(
                                Icons.add,
                                size: 48,
                                color: Colors.deepPurple,
                              ),
                      ),
                      const SizedBox(height: 8),
                      const Text("Blank document"),
                    ],
                  ),
                ),
                const SizedBox(height: 40),
                const Text(
                  "Join a document",
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _idController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: "Document ID",
                          hintText: "e.g. 5287050",
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _joinDocument(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton(
                      onPressed: _joinDocument,
                      child: const Text("Join"),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------- Remote cursor models & overlay ----------------

class _RemoteCursor {
  final int userId;
  final String name;
  final int offset;
  final Color color;

  const _RemoteCursor({
    required this.userId,
    required this.name,
    required this.offset,
    required this.color,
  });
}

class _CursorRepaintNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

class _RemoteCursorsPainter extends CustomPainter {
  final Map<int, _RemoteCursor> cursors;
  final int documentLength;
  final RenderEditor? Function() findRenderEditor;
  final GlobalKey overlayKey;

  _RemoteCursorsPainter({
    required this.cursors,
    required this.documentLength,
    required this.findRenderEditor,
    required this.overlayKey,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (cursors.isEmpty) return;

    final renderEditor = findRenderEditor();
    final overlayBox =
        overlayKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderEditor == null ||
        overlayBox == null ||
        !renderEditor.attached ||
        !renderEditor.hasSize ||
        !overlayBox.attached) {
      return;
    }

    final maxOffset = max(0, documentLength - 1);

    for (final cursor in cursors.values) {
      try {
        final safeOffset = cursor.offset.clamp(0, maxOffset);
        final caretRect = renderEditor.getLocalRectForCaret(
          TextPosition(offset: safeOffset),
        );
        final topLeft = renderEditor.localToGlobal(
          caretRect.topLeft,
          ancestor: overlayBox,
        );
        final localCaret = Rect.fromLTWH(
          topLeft.dx,
          topLeft.dy,
          caretRect.width,
          caretRect.height,
        );

        final caretPaint = Paint()
          ..color = cursor.color
          ..strokeWidth = 2.0;

        canvas.drawLine(
          localCaret.topLeft,
          localCaret.bottomLeft,
          caretPaint,
        );

        final textPainter = TextPainter(
          text: TextSpan(
            text: cursor.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();

        const hPad = 5.0;
        const vPad = 2.0;
        final pillWidth = textPainter.width + hPad * 2;
        final pillHeight = textPainter.height + vPad * 2;

        final labelTop = localCaret.top >= pillHeight + 2
            ? localCaret.top - pillHeight - 2
            : localCaret.top;
        final labelLeft = localCaret.left.clamp(
          0.0,
          max(0.0, size.width - pillWidth),
        );

        final pillRect = Rect.fromLTWH(
          labelLeft,
          labelTop,
          pillWidth,
          pillHeight,
        );

        canvas.drawRRect(
          RRect.fromRectAndRadius(pillRect, const Radius.circular(4)),
          Paint()..color = cursor.color,
        );
        textPainter.paint(
          canvas,
          Offset(pillRect.left + hPad, pillRect.top + vPad),
        );
      } catch (_) {
        // Ignore transient layout mismatches during concurrent edits.
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RemoteCursorsPainter oldDelegate) {
    return oldDelegate.documentLength != documentLength ||
        oldDelegate.cursors != cursors;
  }
}

// ---------------- Editor page ----------------

class EditorPage extends StatefulWidget {
  const EditorPage({super.key, required this.documentId, required this.userId});

  final int documentId;
  final int userId;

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
  final _CursorRepaintNotifier _cursorRepaintNotifier =
      _CursorRepaintNotifier();
  final Map<int, _RemoteCursor> _remoteCursors = {};

  WebSocket? socket;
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

    socket = WebSocket(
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
    if (lastSent == null || now.difference(lastSent) >= _cursorThrottleDuration) {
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
        _controller?.document.compose(
          Delta.fromJson(ops),
          ChangeSource.remote,
        );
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
            _remoteCursors[remoteUserId] = _RemoteCursor(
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
            Text("Document ${widget.documentId}"),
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
                        painter: _RemoteCursorsPainter(
                          cursors: Map<int, _RemoteCursor>.unmodifiable(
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
