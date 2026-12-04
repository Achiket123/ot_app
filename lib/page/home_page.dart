import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ot_app/auth/auth_repo.dart';
import 'package:ot_app/global/auth_singleton.dart';
import 'package:ot_app/page/editor_page.dart';
import 'package:ot_app/utils/req_model.dart';

class DocSummary {
  final int id;
  final String title;
  final int version;
  final DateTime? updatedAt;

  const DocSummary({
    required this.id,
    required this.title,
    required this.version,
    this.updatedAt,
  });

  factory DocSummary.fromMap(Map<String, dynamic> map) {
    final rawId = map["id"];
    final rawVersion = map["version"];
    final rawTitle = (map["title"] as String?)?.trim() ?? "";
    final rawUpdated = map["updated_at"] as String?;
    return DocSummary(
      id: rawId is int ? rawId : (rawId as num).toInt(),
      title: rawTitle.isEmpty ? "Untitled" : rawTitle,
      version: rawVersion is int
          ? rawVersion
          : (rawVersion as num?)?.toInt() ?? 0,
      updatedAt: rawUpdated != null ? DateTime.tryParse(rawUpdated) : null,
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final TextEditingController _idController = TextEditingController();
  final TextEditingController _titleController = TextEditingController();
  final http.Client _httpClient = http.Client();
  final RequestModel _requestModel = RequestModel();
  late final AuthRepo _authRepo = AuthRepo(client: _httpClient);
  bool _creating = false;
  bool _loggingOut = false;
  bool _loadingDocs = false;
  String? _docsError;
  List<DocSummary> _docs = [];

  @override
  void initState() {
    super.initState();
    _fetchDocs();
  }

  @override
  void dispose() {
    _idController.dispose();
    _titleController.dispose();
    _httpClient.close();
    super.dispose();
  }

  Future<void> _fetchDocs() async {
    setState(() {
      _loadingDocs = true;
      _docsError = null;
    });

    final (err, res) = await _requestModel.sendRequest<Map<String, dynamic>>(
      url: "${RequestModel.baseUrl}/docs",
      method: "GET",
      fromMap: (map) => map,
      client: _httpClient,
      requiresAuth: true,
    );

    if (!mounted) return;
    if (err != null) {
      setState(() {
        _loadingDocs = false;
        _docsError = err.toString();
      });
      return;
    }

    final rawDocs = res?.body?["docs"];
    final parsed = <DocSummary>[];
    if (rawDocs is List) {
      for (final item in rawDocs) {
        if (item is Map<String, dynamic>) {
          parsed.add(DocSummary.fromMap(item));
        } else if (item is Map) {
          parsed.add(DocSummary.fromMap(Map<String, dynamic>.from(item)));
        }
      }
    }

    setState(() {
      _docs = parsed;
      _loadingDocs = false;
    });
  }

  Future<void> _openEditor(int id, {String? title}) async {
    final user = AuthSingleton().currentUser;
    if (user == null) {
      AuthSingleton().clearSession();
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            EditorPage(documentId: id, userId: user.ID, title: title),
      ),
    );
    if (mounted) {
      _fetchDocs();
    }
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
    final requestedTitle = _titleController.text.trim();
    setState(() => _creating = true);
    final (id, title, error) = await createNewDoc(title: requestedTitle);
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
    _titleController.clear();
    _openEditor(id, title: title);
  }

  Future<(int?, String?, String?)> createNewDoc({String? title}) async {
    final trimmed = title?.trim() ?? "";
    final (err, res) = await _requestModel.sendRequest<Map<String, dynamic>>(
      url: "${RequestModel.baseUrl}/new-doc",
      method: "POST",
      fromMap: (map) => map,
      body: trimmed.isEmpty
          ? const <String, dynamic>{}
          : <String, dynamic>{"title": trimmed},
      client: _httpClient,
      requiresAuth: true,
    );

    if (err != null) {
      return (null, null, err.toString());
    }

    final docId = res?.body?["id"];
    final resTitle = (res?.body?["title"] as String?)?.trim();
    if (docId is num) {
      final resolvedTitle = (resTitle != null && resTitle.isNotEmpty)
          ? resTitle
          : (trimmed.isNotEmpty ? trimmed : "Untitled");
      return (docId.toInt(), resolvedTitle, null);
    }
    return (null, null, "Invalid server response");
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

  String _formatUpdatedAt(DateTime? dt) {
    if (dt == null) return "";
    final local = dt.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return " • ${local.year}-$month-$day $hour:$minute";
  }

  Widget _buildPagesList() {
    if (_loadingDocs && _docs.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_docsError != null && _docs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _docsError!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.red.shade700),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _fetchDocs,
                child: const Text("Retry"),
              ),
            ],
          ),
        ),
      );
    }
    if (_docs.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: Text("No pages yet. Create one above.")),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _docs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final doc = _docs[index];
        return Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(
              doc.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              "v${doc.version} • ID ${doc.id}${_formatUpdatedAt(doc.updatedAt)}",
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openEditor(doc.id, title: doc.title),
          ),
        );
      },
    );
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
      body: RefreshIndicator(
        onRefresh: _fetchDocs,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "Start a new document",
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _titleController,
                      decoration: const InputDecoration(
                        labelText: "Title (optional)",
                        hintText: "Untitled",
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    InkWell(
                      onTap: _creating ? null : _createDocument,
                      borderRadius: BorderRadius.circular(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 120,
                            height: 140,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(color: Colors.grey.shade300),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: _creating
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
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
                    const SizedBox(height: 24),
                    const Text(
                      "Join a document",
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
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
                    const SizedBox(height: 24),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          "Your pages",
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        IconButton(
                          icon: _loadingDocs
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.refresh),
                          tooltip: "Refresh pages",
                          onPressed: _loadingDocs ? null : _fetchDocs,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _buildPagesList(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
