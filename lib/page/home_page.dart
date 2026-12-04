import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ot_app/auth/auth_repo.dart';
import 'package:ot_app/global/auth_singleton.dart';
import 'package:ot_app/page/editor_page.dart';
import 'package:ot_app/utils/req_model.dart';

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
