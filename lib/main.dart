import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'firebase_options.dart';

const String kCity = 'Brazzaville';
const Color kBrand = Color(0xFF0F5A3F);

// Photos : Cloudinary. Vérifie que le Cloud name est bien le tien.
const String kCloudName = 'bbrxui8e';
const String kUploadPreset = 'mboka_photos';

/// Envoie une photo à Cloudinary et renvoie son lien.
Future<String> uploadPhoto(XFile file) async {
  final bytes = await file.readAsBytes();
  final req = http.MultipartRequest(
    'POST',
    Uri.parse('https://api.cloudinary.com/v1_1/$kCloudName/image/upload'),
  )
    ..fields['upload_preset'] = kUploadPreset
    ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: 'photo.jpg'));
  final res = await http.Response.fromStream(await req.send());
  if (res.statusCode != 200) throw Exception('upload ${res.statusCode}');
  return (jsonDecode(res.body) as Map<String, dynamic>)['secure_url'] as String;
}

/// Version allégée de la photo (format et qualité automatiques, 800 px max).
String lightUrl(String url) =>
    url.replaceFirst('/upload/', '/upload/f_auto,q_auto,w_800/');

/// Utilisateurs que la personne connectée a bloqués : {uid: nom}.
final ValueNotifier<Map<String, String>> blockedUsers = ValueNotifier({});

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const MbokaApp());
}

void _snack(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

class MbokaApp extends StatelessWidget {
  const MbokaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mboka',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: kBrand),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: kBrand,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: StreamBuilder<User?>(
        stream: FirebaseAuth.instance.authStateChanges(),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          return snap.data == null ? const AuthPage() : const HomePage();
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Connexion / inscription / mot de passe oublié
// ---------------------------------------------------------------------------

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  bool _signup = false;
  bool _busy = false;
  String? _error;

  String _msg(String code) {
    switch (code) {
      case 'missing-name':
        return 'Entre ton nom.';
      case 'invalid-email':
        return 'Adresse e-mail invalide.';
      case 'weak-password':
        return 'Mot de passe trop court (6 caractères minimum).';
      case 'email-already-in-use':
        return 'Cette adresse e-mail est déjà utilisée.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'E-mail ou mot de passe incorrect.';
      case 'network-request-failed':
        return 'Pas de connexion internet.';
      case 'too-many-requests':
        return 'Trop d’essais. Réessaie dans quelques minutes.';
      case 'operation-not-allowed':
        return 'La connexion par e-mail n’est pas activée dans Firebase.';
      default:
        return 'Une erreur est survenue ($code).';
    }
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final auth = FirebaseAuth.instance;
      if (_signup) {
        if (_name.text.trim().isEmpty) {
          throw FirebaseAuthException(code: 'missing-name');
        }
        final cred = await auth.createUserWithEmailAndPassword(
          email: _email.text.trim(),
          password: _pass.text,
        );
        await cred.user?.updateDisplayName(_name.text.trim());
      } else {
        await auth.signInWithEmailAndPassword(
          email: _email.text.trim(),
          password: _pass.text,
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = _msg(e.code));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final email = _email.text.trim();
    if (email.isEmpty) {
      setState(() => _error =
          'Entre ton adresse e-mail ci-dessus, puis touche « Mot de passe oublié ».');
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) {
        setState(() => _error = null);
        _snack(
          context,
          'Si un compte existe avec cette adresse, un e-mail de réinitialisation vient d’être envoyé.',
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = _msg(e.code));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Mboka',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w800,
                      color: kBrand,
                    ),
                  ),
                  Text(
                    kCity,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 32),
                  if (_signup) ...[
                    TextField(
                      controller: _name,
                      decoration: const InputDecoration(
                        labelText: 'Ton nom',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Adresse e-mail',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _pass,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Mot de passe',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(_signup ? 'Créer mon compte' : 'Me connecter'),
                    ),
                  ),
                  if (!_signup)
                    TextButton(
                      onPressed: _busy ? null : _reset,
                      child: const Text('Mot de passe oublié ?'),
                    ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _signup = !_signup;
                              _error = null;
                            }),
                    child: Text(
                      _signup
                          ? 'J’ai déjà un compte'
                          : 'Pas encore de compte ? Inscris-toi',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Écran principal avec les 3 onglets
// ---------------------------------------------------------------------------

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser!.uid;
    _sub = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .snapshots()
        .listen((snap) {
      final raw = (snap.data()?['blocked'] as Map?) ?? {};
      blockedUsers.value =
          raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      const FeedPage(),
      ComposePage(onDone: () => setState(() => _tab = 0)),
      const ProfilePage(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Mboka',
              style: TextStyle(fontWeight: FontWeight.w800, color: kBrand),
            ),
            Text(kCity, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      body: pages[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Accueil'),
          NavigationDestination(icon: Icon(Icons.add_box_outlined), label: 'Publier'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profil'),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Fil d'actualité
// ---------------------------------------------------------------------------

String _ago(dynamic ts) {
  if (ts is! Timestamp) return 'à l’instant';
  final diff = DateTime.now().difference(ts.toDate());
  if (diff.inMinutes < 1) return 'à l’instant';
  if (diff.inMinutes < 60) return 'il y a ${diff.inMinutes} min';
  if (diff.inHours < 24) return 'il y a ${diff.inHours} h';
  return 'il y a ${diff.inDays} j';
}

class FeedPage extends StatelessWidget {
  const FeedPage({super.key});

  @override
  Widget build(BuildContext context) {
    final stream = FirebaseFirestore.instance
        .collection('posts')
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Impossible de charger le fil. Vérifie ta connexion.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return ValueListenableBuilder<Map<String, String>>(
          valueListenable: blockedUsers,
          builder: (context, blocked, _) {
            final docs = snap.data!.docs
                .where((d) => !blocked.containsKey(d.data()['uid']))
                .toList();
            if (docs.isEmpty) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Aucune publication pour l’instant. Sois le premier à publier !',
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.only(top: 8),
              itemCount: docs.length,
              itemBuilder: (_, i) => PostCard(docs[i]),
            );
          },
        );
      },
    );
  }
}

class PostCard extends StatelessWidget {
  final DocumentSnapshot<Map<String, dynamic>> doc;
  const PostCard(this.doc, {super.key});

  void _openComments(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => CommentsSheet(doc.reference),
    );
  }

  Future<void> _report(BuildContext context, Map<String, dynamic> d) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Signaler cette publication'),
        children: [
          for (final r in [
            'Spam ou arnaque',
            'Contenu offensant ou haineux',
            'Harcèlement ou menaces',
            'Autre',
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, r),
              child: Text(r),
            ),
        ],
      ),
    );
    if (reason == null) return;
    final me = FirebaseAuth.instance.currentUser!.uid;
    try {
      await FirebaseFirestore.instance.collection('reports').add({
        'postId': doc.id,
        'postUid': d['uid'],
        'reporterUid': me,
        'reason': reason,
        'text': ((d['text'] ?? '') as String).substring(
          0,
          ((d['text'] ?? '') as String).length.clamp(0, 300),
        ),
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (context.mounted) {
        _snack(context, 'Merci, ton signalement a été envoyé.');
      }
    } catch (_) {
      if (context.mounted) _snack(context, 'Signalement impossible. Réessaie.');
    }
  }

  Future<void> _block(BuildContext context, Map<String, dynamic> d) async {
    final name = (d['name'] ?? 'cet utilisateur') as String;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Bloquer $name ?'),
        content: const Text(
          'Tu ne verras plus ses publications ni ses commentaires. Tu pourras le débloquer depuis ton profil.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Bloquer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final me = FirebaseAuth.instance.currentUser!.uid;
    try {
      await FirebaseFirestore.instance.collection('users').doc(me).set({
        'blocked': {(d['uid'] as String): name},
      }, SetOptions(merge: true));
      if (context.mounted) _snack(context, '$name est bloqué(e).');
    } catch (_) {
      if (context.mounted) _snack(context, 'Blocage impossible. Réessaie.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = doc.data() ?? {};
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final likes = List<String>.from(d['likes'] ?? []);
    final liked = likes.contains(uid);
    final name = (d['name'] ?? 'Anonyme') as String;
    final mine = d['uid'] == uid;

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  child: Text(name.isEmpty ? '?' : name[0].toUpperCase()),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        _ago(d['createdAt']),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Options',
                  onSelected: (v) {
                    if (v == 'delete') doc.reference.delete();
                    if (v == 'report') _report(context, d);
                    if (v == 'block') _block(context, d);
                  },
                  itemBuilder: (_) => mine
                      ? const [
                          PopupMenuItem(value: 'delete', child: Text('Supprimer')),
                        ]
                      : const [
                          PopupMenuItem(value: 'report', child: Text('Signaler')),
                          PopupMenuItem(
                            value: 'block',
                            child: Text('Bloquer cet utilisateur'),
                          ),
                        ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(d['text'] ?? ''),
            if (d['imageUrl'] is String) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(
                  lightUrl(d['imageUrl'] as String),
                  width: double.infinity,
                  fit: BoxFit.cover,
                  loadingBuilder: (c, child, p) => p == null
                      ? child
                      : const SizedBox(
                          height: 200,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                  errorBuilder: (c, e, st) => const SizedBox(
                    height: 80,
                    child: Center(child: Text('Photo indisponible')),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                TextButton.icon(
                  onPressed: () => doc.reference.update({
                    'likes': liked
                        ? FieldValue.arrayRemove([uid])
                        : FieldValue.arrayUnion([uid]),
                  }),
                  icon: Icon(
                    liked ? Icons.favorite : Icons.favorite_border,
                    color: liked ? Colors.red : null,
                  ),
                  label: Text('${likes.length}'),
                ),
                TextButton.icon(
                  onPressed: () => _openComments(context),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: Text('${d['commentCount'] ?? 0}'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Commentaires
// ---------------------------------------------------------------------------

class CommentsSheet extends StatefulWidget {
  final DocumentReference<Map<String, dynamic>> post;
  const CommentsSheet(this.post, {super.key});

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  final _ctrl = TextEditingController();

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    final user = FirebaseAuth.instance.currentUser!;
    _ctrl.clear();
    await widget.post.collection('comments').add({
      'uid': user.uid,
      'name': user.displayName ?? 'Anonyme',
      'text': text,
      'createdAt': FieldValue.serverTimestamp(),
    });
    await widget.post.update({'commentCount': FieldValue.increment(1)});
  }

  @override
  Widget build(BuildContext context) {
    final stream =
        widget.post.collection('comments').orderBy('createdAt').snapshots();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Commentaires',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ),
            Expanded(
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: stream,
                builder: (context, snap) {
                  if (!snap.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return ValueListenableBuilder<Map<String, String>>(
                    valueListenable: blockedUsers,
                    builder: (context, blocked, _) {
                      final docs = snap.data!.docs
                          .where((c) => !blocked.containsKey(c.data()['uid']))
                          .toList();
                      if (docs.isEmpty) {
                        return const Center(
                          child: Text('Pas encore de commentaire.'),
                        );
                      }
                      return ListView(
                        children: docs.map((c) {
                          final d = c.data();
                          return ListTile(
                            title: Text(d['name'] ?? 'Anonyme'),
                            subtitle: Text(d['text'] ?? ''),
                            trailing: Text(
                              _ago(d['createdAt']),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          );
                        }).toList(),
                      );
                    },
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      maxLength: 200,
                      decoration: const InputDecoration(
                        hintText: 'Écrire un commentaire',
                        counterText: '',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _send,
                    icon: const Icon(Icons.send),
                    tooltip: 'Envoyer',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Publier
// ---------------------------------------------------------------------------

class ComposePage extends StatefulWidget {
  final VoidCallback onDone;
  const ComposePage({super.key, required this.onDone});

  @override
  State<ComposePage> createState() => _ComposePageState();
}

class _ComposePageState extends State<ComposePage> {
  final _ctrl = TextEditingController();
  final _picker = ImagePicker();
  XFile? _photo;
  Uint8List? _preview;
  bool _busy = false;

  Future<void> _pick() async {
    try {
      final f = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1080,
        maxHeight: 1080,
        imageQuality: 75,
      );
      if (f == null) return;
      final bytes = await f.readAsBytes();
      setState(() {
        _photo = f;
        _preview = bytes;
      });
    } catch (_) {
      if (mounted) _snack(context, 'Impossible d’ouvrir la photo.');
    }
  }

  Future<void> _publish() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      _snack(
        context,
        _photo == null ? 'Écris un message.' : 'Ajoute une légende à ta photo.',
      );
      return;
    }
    final user = FirebaseAuth.instance.currentUser!;
    setState(() => _busy = true);
    try {
      String? url;
      if (_photo != null) url = await uploadPhoto(_photo!);
      await FirebaseFirestore.instance.collection('posts').add({
        'uid': user.uid,
        'name': user.displayName ?? 'Anonyme',
        'text': text,
        'likes': <String>[],
        'commentCount': 0,
        if (url != null) 'imageUrl': url,
        'createdAt': FieldValue.serverTimestamp(),
      });
      _ctrl.clear();
      setState(() {
        _photo = null;
        _preview = null;
      });
      widget.onDone();
    } catch (e) {
      if (mounted) {
        _snack(context, 'Publication impossible. Vérifie ta connexion et réessaie.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _ctrl,
            maxLength: 500,
            maxLines: 5,
            decoration: const InputDecoration(
              hintText: 'Quoi de neuf ?',
              border: OutlineInputBorder(),
            ),
          ),
          if (_preview != null) ...[
            const SizedBox(height: 12),
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(
                    _preview!,
                    width: double.infinity,
                    height: 240,
                    fit: BoxFit.cover,
                  ),
                ),
                Positioned(
                  top: 4,
                  right: 4,
                  child: IconButton.filled(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _photo = null;
                              _preview = null;
                            }),
                    icon: const Icon(Icons.close),
                    tooltip: 'Retirer la photo',
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : _pick,
                icon: const Icon(Icons.photo_outlined),
                label: const Text('Photo'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _busy ? null : _publish,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(_busy ? 'Envoi…' : 'Publier'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Profil (déconnexion, utilisateurs bloqués, suppression du compte)
// ---------------------------------------------------------------------------

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  Future<void> _deleteAccount(BuildContext context) async {
    final user = FirebaseAuth.instance.currentUser!;
    final pass = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer mon compte'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Ton compte et tes publications seront supprimés définitivement. Entre ton mot de passe pour confirmer.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: pass,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Mot de passe',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: user.email!, password: pass.text),
      );
      final db = FirebaseFirestore.instance;
      final posts =
          await db.collection('posts').where('uid', isEqualTo: user.uid).get();
      for (final p in posts.docs) {
        await p.reference.delete();
      }
      await db.collection('users').doc(user.uid).delete();
      await user.delete();
      blockedUsers.value = {};
    } on FirebaseAuthException catch (e) {
      if (context.mounted) {
        _snack(
          context,
          (e.code == 'wrong-password' || e.code == 'invalid-credential')
              ? 'Mot de passe incorrect.'
              : 'Suppression impossible (${e.code}).',
        );
      }
    } catch (_) {
      if (context.mounted) _snack(context, 'Suppression impossible. Réessaie.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser!;
    final name = user.displayName ?? 'Anonyme';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: CircleAvatar(
            radius: 40,
            child: Text(
              name.isEmpty ? '?' : name[0].toUpperCase(),
              style: const TextStyle(fontSize: 32),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            name,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
        ),
        Center(child: Text(user.email ?? '')),
        const SizedBox(height: 24),
        ValueListenableBuilder<Map<String, String>>(
          valueListenable: blockedUsers,
          builder: (context, blocked, _) {
            if (blocked.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Utilisateurs bloqués',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                for (final e in blocked.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(e.value),
                    trailing: TextButton(
                      onPressed: () => FirebaseFirestore.instance
                          .collection('users')
                          .doc(user.uid)
                          .update({'blocked.${e.key}': FieldValue.delete()}),
                      child: const Text('Débloquer'),
                    ),
                  ),
                const SizedBox(height: 16),
              ],
            );
          },
        ),
        OutlinedButton.icon(
          onPressed: () {
            blockedUsers.value = {};
            FirebaseAuth.instance.signOut();
          },
          icon: const Icon(Icons.logout),
          label: const Text('Se déconnecter'),
        ),
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: () => _deleteAccount(context),
          icon: Icon(Icons.delete_forever,
              color: Theme.of(context).colorScheme.error),
          label: Text(
            'Supprimer mon compte',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
  }
}
