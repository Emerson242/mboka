import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_options.dart';

const String kCity = 'Brazzaville';
const String kAppLink = 'https://mboka-8dbdf.web.app';

// Photos : Cloudinary.
const String kCloudName = 'bbrxui8e';
const String kUploadPreset = 'mboka_photos';

// ---------------------------------------------------------------------------
// Réglages (enregistrés sur l'appareil)
// ---------------------------------------------------------------------------

const List<String> kAccentNames = ['Vert', 'Bleu', 'Violet', 'Orange', 'Rose', 'Turquoise'];
const List<Color> kAccentColors = [
  Color(0xFF0F5A3F),
  Color(0xFF2F5DA8),
  Color(0xFF8A3F9B),
  Color(0xFFB5532A),
  Color(0xFFC2417A),
  Color(0xFF1E7C8C),
];
const List<Color> kStoryColors = [
  Color(0xFF0F5A3F),
  Color(0xFF2F5DA8),
  Color(0xFF8A3F9B),
  Color(0xFFB5532A),
  Color(0xFFC2417A),
  Color(0xFF14213D),
];

class AppSettings extends ChangeNotifier {
  ThemeMode themeMode = ThemeMode.system;
  int accentIndex = 0;
  bool glass = true;
  bool saver = false;
  bool showOnline = true;
  bool notifs = true;

  Color get accent => kAccentColors[accentIndex];

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final t = p.getInt('themeMode') ?? 0;
      themeMode = (t >= 0 && t < 3) ? ThemeMode.values[t] : ThemeMode.system;
      final a = p.getInt('accent') ?? 0;
      accentIndex = (a >= 0 && a < kAccentColors.length) ? a : 0;
      glass = p.getBool('glass') ?? true;
      saver = p.getBool('saver') ?? false;
      showOnline = p.getBool('showOnline') ?? true;
      notifs = p.getBool('notifs') ?? true;
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt('themeMode', themeMode.index);
      await p.setInt('accent', accentIndex);
      await p.setBool('glass', glass);
      await p.setBool('saver', saver);
      await p.setBool('showOnline', showOnline);
      await p.setBool('notifs', notifs);
    } catch (_) {}
  }

  void _changed() {
    notifyListeners();
    _save();
  }

  void setThemeMode(ThemeMode m) {
    themeMode = m;
    _changed();
  }

  void setAccent(int i) {
    accentIndex = i;
    _changed();
  }

  void setGlass(bool v) {
    glass = v;
    _changed();
  }

  void setSaver(bool v) {
    saver = v;
    _changed();
  }

  void setShowOnline(bool v) {
    showOnline = v;
    _changed();
  }

  void setNotifs(bool v) {
    notifs = v;
    _changed();
  }
}

final AppSettings settings = AppSettings();

// ---------------------------------------------------------------------------
// Données partagées dans toute l'appli (alimentées par HomePage)
// ---------------------------------------------------------------------------

typedef Doc = QueryDocumentSnapshot<Map<String, dynamic>>;

/// Utilisateurs bloqués par la personne connectée : {uid: nom}.
final ValueNotifier<Map<String, String>> blockedUsers = ValueNotifier({});

/// Profils publics (nom, en ligne, dernière connexion) : {uid: données}.
final ValueNotifier<Map<String, Map<String, dynamic>>> profilesById = ValueNotifier({});

/// Alertes reçues, stories des dernières 24 h, stories déjà vues.
final ValueNotifier<List<Doc>> notifDocs = ValueNotifier([]);
final ValueNotifier<int> unreadCount = ValueNotifier(0);
final ValueNotifier<List<Doc>> storyDocs = ValueNotifier([]);
final ValueNotifier<Set<String>> seenStories = ValueNotifier({});

/// Mes discussions et le nombre total de messages non lus.
final ValueNotifier<List<Doc>> myChats = ValueNotifier([]);
final ValueNotifier<int> chatsUnread = ValueNotifier(0);

String chatIdFor(String a, String b) => a.compareTo(b) < 0 ? '${a}_$b' : '${b}_$a';

// Créé une seule fois pour éviter de reconnecter le flux à chaque changement de thème.
final Stream<User?> _authStream = FirebaseAuth.instance.authStateChanges();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await settings.load();
  runApp(const MbokaApp());
}

// ---------------------------------------------------------------------------
// Outils communs
// ---------------------------------------------------------------------------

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

/// Version allégée de la photo (plus légère encore avec l'économiseur de données).
String lightUrl(String url, {int w = 800}) {
  final width = settings.saver ? (w > 480 ? 480 : w) : w;
  final q = settings.saver ? 'q_auto:low' : 'q_auto';
  return url.replaceFirst('/upload/', '/upload/f_auto,$q,w_$width/');
}

void _snack(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

String _ago(dynamic ts) {
  if (ts is! Timestamp) return 'à l’instant';
  final diff = DateTime.now().difference(ts.toDate());
  if (diff.inMinutes < 1) return 'à l’instant';
  if (diff.inMinutes < 60) return 'il y a ${diff.inMinutes} min';
  if (diff.inHours < 24) return 'il y a ${diff.inHours} h';
  return 'il y a ${diff.inDays} j';
}

int _ms(dynamic ts) => ts is Timestamp
    ? ts.millisecondsSinceEpoch
    : DateTime.now().millisecondsSinceEpoch;

Color? _bg() => settings.glass ? Colors.transparent : null;

Widget? _glassFill(BuildContext context, double alpha) {
  if (!settings.glass) return null;
  return ClipRect(
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
      child: Container(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: alpha),
      ),
    ),
  );
}

/// En ligne = a signalé sa présence il y a moins de ~3 minutes.
bool isOnline(Map<String, dynamic>? p) {
  if (p == null || p['online'] != true) return false;
  final t = p['lastSeen'];
  if (t is! Timestamp) return true;
  return DateTime.now().difference(t.toDate()).inSeconds < 200;
}

String presenceText(Map<String, dynamic>? p) {
  if (p == null) return 'Hors ligne';
  if (isOnline(p)) return 'En ligne';
  if (p['showOnline'] == false) return 'Hors ligne';
  final t = p['lastSeen'];
  if (t is Timestamp) return 'Vu ${_ago(t)}';
  return 'Hors ligne';
}

/// Signale la présence de la personne (toutes les 90 s tant que l'appli est ouverte).
void setPresence(bool online) {
  final user = FirebaseAuth.instance.currentUser;
  final name = user?.displayName;
  if (user == null || name == null || name.isEmpty) return;
  FirebaseFirestore.instance.collection('profiles').doc(user.uid).set({
    'name': name,
    'online': online && settings.showOnline,
    'showOnline': settings.showOnline,
    'lastSeen': FieldValue.serverTimestamp(),
  }, SetOptions(merge: true)).catchError((_) {});
}

Future<void> sendNotification({
  required String id,
  required String toUid,
  required String type,
  required String postId,
  String text = '',
}) async {
  final me = FirebaseAuth.instance.currentUser;
  if (me == null || toUid == me.uid) return;
  try {
    await FirebaseFirestore.instance.collection('notifications').doc(id).set({
      'toUid': toUid,
      'fromUid': me.uid,
      'fromName': me.displayName ?? 'Quelqu’un',
      'type': type,
      'postId': postId,
      'text': text.length > 100 ? text.substring(0, 100) : text,
      'read': false,
      'createdAt': FieldValue.serverTimestamp(),
    });
  } catch (_) {}
}

Future<void> confirmBlock(BuildContext context, String uid, String name) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Bloquer $name ?'),
      content: const Text(
        'Tu ne verras plus ses publications, ses stories ni ses commentaires. Tu pourras le débloquer dans Vous > Confidentialité.',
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
      'blocked': {uid: name},
    }, SetOptions(merge: true));
    if (context.mounted) _snack(context, '$name est bloqué(e).');
  } catch (_) {
    if (context.mounted) _snack(context, 'Blocage impossible. Réessaie.');
  }
}

Future<void> deleteAccount(BuildContext context) async {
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
            'Ton compte, tes publications et tes stories seront supprimés définitivement. Entre ton mot de passe pour confirmer.',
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
    for (final col in ['posts', 'stories']) {
      final snap = await db.collection(col).where('uid', isEqualTo: user.uid).get();
      for (final d in snap.docs) {
        await d.reference.delete();
      }
    }
    await db.collection('users').doc(user.uid).delete();
    await db.collection('profiles').doc(user.uid).delete();
    await user.delete();
    blockedUsers.value = {};
    myChats.value = [];
    chatsUnread.value = 0;
    if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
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

Future<void> signOutNow() async {
  setPresence(false);
  blockedUsers.value = {};
  profilesById.value = {};
  notifDocs.value = [];
  unreadCount.value = 0;
  storyDocs.value = [];
  myChats.value = [];
  chatsUnread.value = 0;
  await FirebaseAuth.instance.signOut();
}

// ---------------------------------------------------------------------------
// Composants visuels
// ---------------------------------------------------------------------------

/// Fond dégradé derrière l'interface quand l'effet transparent est activé.
class AppBackground extends StatelessWidget {
  final Widget child;
  const AppBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        if (!settings.glass) return child;
        final dark = Theme.of(context).brightness == Brightness.dark;
        final c = settings.accent;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? [const Color(0xFF0B1210), c.withValues(alpha: 0.55), const Color(0xFF0B1210)]
                  : [c.withValues(alpha: 0.30), const Color(0xFFF4F7F5), c.withValues(alpha: 0.38)],
            ),
          ),
          child: child,
        );
      },
    );
  }
}

/// Carte normale, ou carte en verre dépoli si l'effet est activé.
class GlassCard extends StatelessWidget {
  final Widget child;
  const GlassCard({super.key, required this.child});

  static const _margin = EdgeInsets.fromLTRB(12, 0, 12, 12);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        if (!settings.glass) return Card(margin: _margin, child: child);
        final dark = Theme.of(context).brightness == Brightness.dark;
        return Padding(
          padding: _margin,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: dark ? 0.08 : 0.5),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: dark ? 0.14 : 0.7),
                  ),
                ),
                child: Material(type: MaterialType.transparency, child: child),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Avatar avec pastille verte quand la personne est en ligne.
class UserAvatar extends StatelessWidget {
  final String uid;
  final String name;
  final double radius;
  final bool dot;
  const UserAvatar({
    super.key,
    required this.uid,
    required this.name,
    this.radius = 20,
    this.dot = true,
  });

  @override
  Widget build(BuildContext context) {
    final color =
        kAccentColors[uid.codeUnits.fold<int>(0, (a, b) => a + b) % kAccentColors.length];
    final avatar = CircleAvatar(
      radius: radius,
      backgroundColor: color,
      foregroundColor: Colors.white,
      child: Text(
        name.isEmpty ? '?' : name[0].toUpperCase(),
        style: TextStyle(fontSize: radius * 0.9, fontWeight: FontWeight.w700),
      ),
    );
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (!dot || uid == me) return avatar;
    return ValueListenableBuilder<Map<String, Map<String, dynamic>>>(
      valueListenable: profilesById,
      builder: (context, m, _) {
        if (!isOnline(m[uid])) return avatar;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            avatar,
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: radius * 0.55,
                height: radius * 0.55,
                decoration: BoxDecoration(
                  color: const Color(0xFF22C55E),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.surface,
                    width: 2,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class PageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
                ),
                if (subtitle != null)
                  Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// Page secondaire (réglages, composition...) avec le même fond que le reste.
class SubPage extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const SubPage({super.key, required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final glass = settings.glass;
          return Scaffold(
            backgroundColor: _bg(),
            appBar: AppBar(
              title: Text(title),
              backgroundColor: glass ? Colors.transparent : null,
              surfaceTintColor: glass ? Colors.transparent : null,
              flexibleSpace: _glassFill(context, 0.35),
            ),
            body: ListView(padding: const EdgeInsets.all(16), children: children),
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Application
// ---------------------------------------------------------------------------

class MbokaApp extends StatelessWidget {
  const MbokaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => MaterialApp(
        title: 'Mboka',
        debugShowCheckedModeBanner: false,
        themeMode: settings.themeMode,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: settings.accent),
          useMaterial3: true,
        ),
        darkTheme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: settings.accent,
            brightness: Brightness.dark,
          ),
          useMaterial3: true,
        ),
        home: StreamBuilder<User?>(
          stream: _authStream,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            return snap.data == null ? const AuthPage() : const HomePage();
          },
        ),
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
      case 'missing-password':
        return 'Entre ton mot de passe.';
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
        final name = _name.text.trim();
        if (name.isEmpty) throw FirebaseAuthException(code: 'missing-name');
        final cred = await auth.createUserWithEmailAndPassword(
          email: _email.text.trim(),
          password: _pass.text,
        );
        await cred.user?.updateDisplayName(name);
        try {
          await FirebaseFirestore.instance
              .collection('profiles')
              .doc(cred.user!.uid)
              .set({'name': name});
        } catch (_) {}
      } else {
        if (_pass.text.isEmpty) {
          throw FirebaseAuthException(code: 'missing-password');
        }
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
    final primary = Theme.of(context).colorScheme.primary;
    return AppBackground(
      child: Scaffold(
        backgroundColor: _bg(),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Mboka',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w800,
                        color: primary,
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
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Écran principal : 4 onglets + écoute des données partagées
// ---------------------------------------------------------------------------

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  int _tab = 0;
  Timer? _beat;
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final db = FirebaseFirestore.instance;

    setPresence(true);
    _beat = Timer.periodic(const Duration(seconds: 90), (_) => setPresence(true));

    _subs.add(db.collection('users').doc(uid).snapshots().listen((snap) {
      final raw = (snap.data()?['blocked'] as Map?) ?? {};
      blockedUsers.value =
          raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    }, onError: (_) {}));

    _subs.add(db.collection('profiles').limit(200).snapshots().listen((s) {
      profilesById.value = {for (final d in s.docs) d.id: d.data()};
    }, onError: (_) {}));

    _subs.add(db
        .collection('notifications')
        .where('toUid', isEqualTo: uid)
        .limit(100)
        .snapshots()
        .listen((s) {
      final docs = s.docs.toList()
        ..sort((a, b) => _ms(b.data()['createdAt']).compareTo(_ms(a.data()['createdAt'])));
      notifDocs.value = docs;
      unreadCount.value = docs.where((d) => d.data()['read'] != true).length;
    }, onError: (_) {}));

    _subs.add(db
        .collection('chats')
        .where('members', arrayContains: uid)
        .snapshots()
        .listen((s) {
      myChats.value = s.docs;
      var n = 0;
      for (final d in s.docs) {
        final m = d.data();
        if ((m['lastMessage'] ?? '') == '') continue;
        final u = (m['unread'] as Map?)?[uid];
        if (u is num) n += u.toInt();
      }
      chatsUnread.value = n;
    }, onError: (_) {}));

    final cutoff = Timestamp.fromDate(DateTime.now().subtract(const Duration(hours: 24)));
    _subs.add(db
        .collection('stories')
        .where('createdAt', isGreaterThan: cutoff)
        .orderBy('createdAt')
        .snapshots()
        .listen((s) => storyDocs.value = s.docs, onError: (_) {}));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setPresence(true);
      _beat?.cancel();
      _beat = Timer.periodic(const Duration(seconds: 90), (_) => setPresence(true));
    } else {
      _beat?.cancel();
      setPresence(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _beat?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final glass = settings.glass;
          final scheme = Theme.of(context).colorScheme;
          final pages = [
            const FeedPage(),
            const ChatsPage(),
            const PeoplePage(),
            const NotificationsPage(),
            const ProfilePage(),
          ];
          final bar = NavigationBar(
            selectedIndex: _tab,
            backgroundColor: glass ? Colors.transparent : null,
            surfaceTintColor: glass ? Colors.transparent : null,
            elevation: glass ? 0.0 : null,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: 'Accueil',
              ),
              NavigationDestination(
                icon: ValueListenableBuilder<int>(
                  valueListenable: chatsUnread,
                  builder: (context, n, _) => Badge(
                    isLabelVisible: n > 0,
                    label: Text(n > 99 ? '99+' : '$n'),
                    child: const Icon(Icons.chat_bubble_outline),
                  ),
                ),
                selectedIcon: const Icon(Icons.chat_bubble),
                label: 'Discussions',
              ),
              const NavigationDestination(
                icon: Icon(Icons.people_outline),
                selectedIcon: Icon(Icons.people),
                label: 'Personnes',
              ),
              NavigationDestination(
                icon: ValueListenableBuilder<int>(
                  valueListenable: unreadCount,
                  builder: (context, n, _) => Badge(
                    isLabelVisible: n > 0 && settings.notifs,
                    label: Text(n > 99 ? '99+' : '$n'),
                    child: const Icon(Icons.notifications_none),
                  ),
                ),
                label: 'Alertes',
              ),
              const NavigationDestination(
                icon: Icon(Icons.person_outline),
                selectedIcon: Icon(Icons.person),
                label: 'Vous',
              ),
            ],
          );
          return Scaffold(
            extendBody: glass,
            backgroundColor: _bg(),
            body: SafeArea(
              bottom: false,
              child: IndexedStack(index: _tab, children: pages),
            ),
            floatingActionButton: _tab == 0
                ? FloatingActionButton.extended(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const ComposePage()),
                    ),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Publier'),
                  )
                : null,
            bottomNavigationBar: glass
                ? ClipRect(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: Container(
                        color: scheme.surface.withValues(alpha: 0.35),
                        child: bar,
                      ),
                    ),
                  )
                : bar,
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Accueil : stories + publications
// ---------------------------------------------------------------------------

class FeedPage extends StatelessWidget {
  const FeedPage({super.key});

  @override
  Widget build(BuildContext context) {
    final stream = FirebaseFirestore.instance
        .collection('posts')
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots();
    final pad = const EdgeInsets.only(bottom: 90) + MediaQuery.of(context).padding;
    const header = PageHeader(title: 'Mboka', subtitle: kCity);

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return ListView(
            padding: pad,
            children: const [
              header,
              StoriesBar(),
              Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Impossible de charger le fil. Vérifie ta connexion.',
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          );
        }
        if (!snap.hasData) {
          return ListView(
            padding: pad,
            children: const [
              header,
              Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
          );
        }
        return ValueListenableBuilder<Map<String, String>>(
          valueListenable: blockedUsers,
          builder: (context, blocked, _) {
            final docs = snap.data!.docs
                .where((d) => !blocked.containsKey(d.data()['uid']))
                .toList();
            return ListView.builder(
              padding: pad,
              itemCount: docs.isEmpty ? 3 : docs.length + 2,
              itemBuilder: (_, i) {
                if (i == 0) return header;
                if (i == 1) return const StoriesBar();
                if (docs.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Aucune publication pour l’instant. Sois le premier à publier !',
                      textAlign: TextAlign.center,
                    ),
                  );
                }
                return PostCard(docs[i - 2]);
              },
            );
          },
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Stories (visibles 24 h)
// ---------------------------------------------------------------------------

class StoriesBar extends StatelessWidget {
  const StoriesBar({super.key});

  void _open(BuildContext context, List<Map<String, dynamic>> list) {
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => StoryViewer(stories: list),
      ),
    );
  }

  void _create(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const StoryComposerPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser!;
    final primary = Theme.of(context).colorScheme.primary;

    Widget bubble({
      required String uid,
      required String name,
      required bool hasStory,
      required bool seen,
      required VoidCallback onTap,
      bool addBadge = false,
      VoidCallback? onAdd,
    }) {
      final avatar = UserAvatar(uid: uid, name: name, radius: 28, dot: false);
      return SizedBox(
        width: 78,
        child: Column(
          children: [
            InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: hasStory
                            ? (seen ? Colors.grey : primary)
                            : Colors.transparent,
                        width: 2.5,
                      ),
                    ),
                    child: avatar,
                  ),
                  if (addBadge)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: GestureDetector(
                        onTap: onAdd,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: primary,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Theme.of(context).colorScheme.surface,
                              width: 2,
                            ),
                          ),
                          child: const Icon(Icons.add, size: 14, color: Colors.white),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      );
    }

    return ListenableBuilder(
      listenable: Listenable.merge([storyDocs, blockedUsers, seenStories]),
      builder: (context, _) {
        final blocked = blockedUsers.value;
        final seen = seenStories.value;
        final limit = DateTime.now().subtract(const Duration(hours: 24)).millisecondsSinceEpoch;
        final groups = <String, List<Map<String, dynamic>>>{};
        for (final d in storyDocs.value) {
          final m = d.data();
          final uid = m['uid'] as String?;
          if (uid == null || blocked.containsKey(uid)) continue;
          if (_ms(m['createdAt']) < limit) continue;
          groups.putIfAbsent(uid, () => []).add({...m, 'id': d.id});
        }
        final mine = groups[me.uid];
        final others = groups.keys.where((k) => k != me.uid).toList()
          ..sort((a, b) => _ms(groups[b]!.last['createdAt'])
              .compareTo(_ms(groups[a]!.last['createdAt'])));

        return SizedBox(
          height: 108,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            children: [
              bubble(
                uid: me.uid,
                name: 'Ta story',
                hasStory: mine != null,
                seen: mine != null && mine.every((s) => seen.contains(s['id'])),
                onTap: () => mine == null ? _create(context) : _open(context, mine),
                addBadge: true,
                onAdd: () => _create(context),
              ),
              for (final uid in others)
                bubble(
                  uid: uid,
                  name: (groups[uid]!.first['name'] ?? 'Anonyme') as String,
                  hasStory: true,
                  seen: groups[uid]!.every((s) => seen.contains(s['id'])),
                  onTap: () => _open(context, groups[uid]!),
                ),
            ],
          ),
        );
      },
    );
  }
}

class StoryViewer extends StatefulWidget {
  final List<Map<String, dynamic>> stories;
  const StoryViewer({super.key, required this.stories});

  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 6));
  int _i = 0;

  Map<String, dynamic> get _s => widget.stories[_i];

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((status) {
      if (status == AnimationStatus.completed) _next();
    });
    _c.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) => _markSeen());
  }

  void _markSeen() {
    final id = _s['id'] as String;
    if (seenStories.value.contains(id)) return;
    seenStories.value = {...seenStories.value, id};
  }

  void _next() {
    if (!mounted) return;
    if (_i < widget.stories.length - 1) {
      setState(() => _i++);
      _c.forward(from: 0);
      _markSeen();
    } else {
      Navigator.of(context).pop();
    }
  }

  void _prev() {
    if (_i > 0) setState(() => _i--);
    _c.forward(from: 0);
  }

  Future<void> _delete() async {
    final id = _s['id'] as String;
    try {
      await FirebaseFirestore.instance.collection('stories').doc(id).delete();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) _snack(context, 'Suppression impossible.');
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final me = FirebaseAuth.instance.currentUser!.uid;
    final name = (s['name'] ?? 'Anonyme') as String;
    final isPhoto = s['kind'] == 'photo' && s['imageUrl'] is String;
    final bgIndex = (s['bg'] is int) ? (s['bg'] as int) % kStoryColors.length : 0;
    final text = (s['text'] ?? '') as String;

    final Widget content = isPhoto
        ? Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                lightUrl(s['imageUrl'] as String, w: 1080),
                fit: BoxFit.contain,
                loadingBuilder: (c, child, p) => p == null
                    ? child
                    : const Center(child: CircularProgressIndicator()),
                errorBuilder: (c, e, st) => const Center(
                  child: Text('Photo indisponible', style: TextStyle(color: Colors.white)),
                ),
              ),
              if (text.isNotEmpty)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    width: double.infinity,
                    color: Colors.black54,
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 40),
                    child: Text(
                      text,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 18),
                    ),
                  ),
                ),
            ],
          )
        : Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [kStoryColors[bgIndex], Colors.black87],
              ),
            ),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(32),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 28,
                fontWeight: FontWeight.w700,
              ),
            ),
          );

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTapUp: (d) {
          final w = MediaQuery.of(context).size.width;
          if (d.localPosition.dx < w / 3) {
            _prev();
          } else {
            _next();
          }
        },
        onLongPressStart: (_) => _c.stop(),
        onLongPressEnd: (_) => _c.forward(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            content,
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: Row(
                      children: [
                        for (var k = 0; k < widget.stories.length; k++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              child: AnimatedBuilder(
                                animation: _c,
                                builder: (context, _) => LinearProgressIndicator(
                                  value: k < _i ? 1 : (k == _i ? _c.value : 0),
                                  minHeight: 3,
                                  backgroundColor: Colors.white24,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
                    child: Row(
                      children: [
                        UserAvatar(uid: (s['uid'] ?? '') as String, name: name, radius: 18, dot: false),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                _ago(s['createdAt']),
                                style: const TextStyle(color: Colors.white70, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        if (s['uid'] == me)
                          IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.white),
                            tooltip: 'Supprimer cette story',
                            onPressed: _delete,
                          ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white),
                          tooltip: 'Fermer',
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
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

class StoryComposerPage extends StatefulWidget {
  const StoryComposerPage({super.key});

  @override
  State<StoryComposerPage> createState() => _StoryComposerPageState();
}

class _StoryComposerPageState extends State<StoryComposerPage> {
  final _ctrl = TextEditingController();
  final _picker = ImagePicker();
  XFile? _photo;
  Uint8List? _preview;
  int _bg = 0;
  bool _busy = false;

  Future<void> _pick() async {
    try {
      final f = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1080,
        maxHeight: 1920,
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
    if (_photo == null && text.isEmpty) {
      _snack(context, 'Écris un texte ou ajoute une photo.');
      return;
    }
    final user = FirebaseAuth.instance.currentUser!;
    setState(() => _busy = true);
    try {
      String? url;
      if (_photo != null) url = await uploadPhoto(_photo!);
      await FirebaseFirestore.instance.collection('stories').add({
        'uid': user.uid,
        'name': user.displayName ?? 'Anonyme',
        'kind': url != null ? 'photo' : 'text',
        'text': text,
        'bg': _bg,
        if (url != null) 'imageUrl': url,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) _snack(context, 'Publication impossible. Réessaie.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SubPage(
      title: 'Nouvelle story',
      children: [
        if (_preview != null)
          Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.memory(
                  _preview!,
                  width: double.infinity,
                  height: 300,
                  fit: BoxFit.cover,
                ),
              ),
              Positioned(
                top: 6,
                right: 6,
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
          )
        else
          Container(
            height: 220,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [kStoryColors[_bg], Colors.black87],
              ),
            ),
            child: Text(
              _ctrl.text.isEmpty ? 'Ton texte ici' : _ctrl.text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        const SizedBox(height: 12),
        TextField(
          controller: _ctrl,
          maxLength: 200,
          maxLines: 3,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: _preview == null ? 'Écris ta story' : 'Ajoute une légende (facultatif)',
            border: const OutlineInputBorder(),
          ),
        ),
        if (_preview == null) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            children: [
              for (var i = 0; i < kStoryColors.length; i++)
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => setState(() => _bg = i),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: kStoryColors[i],
                      shape: BoxShape.circle,
                      border: _bg == i
                          ? Border.all(
                              color: Theme.of(context).colorScheme.onSurface,
                              width: 3,
                            )
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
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
                  child: Text(_busy ? 'Envoi…' : 'Publier la story'),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Ta story reste visible 24 heures.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Publications
// ---------------------------------------------------------------------------

class PostCard extends StatelessWidget {
  final DocumentSnapshot<Map<String, dynamic>> doc;
  const PostCard(this.doc, {super.key});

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
    final text = (d['text'] ?? '') as String;
    try {
      await FirebaseFirestore.instance.collection('reports').add({
        'postId': doc.id,
        'postUid': d['uid'],
        'reporterUid': me,
        'reason': reason,
        'text': text.length > 300 ? text.substring(0, 300) : text,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (context.mounted) {
        _snack(context, 'Merci, ton signalement a été envoyé.');
      }
    } catch (_) {
      if (context.mounted) _snack(context, 'Signalement impossible. Réessaie.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = doc.data() ?? {};
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final authorUid = (d['uid'] ?? '') as String;
    final likes = List<String>.from(d['likes'] ?? []);
    final liked = likes.contains(uid);
    final name = (d['name'] ?? 'Anonyme') as String;
    final mine = authorUid == uid;
    final nComments = (d['commentCount'] ?? 0) as int;

    return GlassCard(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                UserAvatar(uid: authorUid, name: name),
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
                    if (v == 'block') confirmBlock(context, authorUid, name);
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
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              children: [
                IconButton(
                  tooltip: liked ? 'Je n’aime plus' : 'J’aime',
                  onPressed: () async {
                    await doc.reference.update({
                      'likes': liked
                          ? FieldValue.arrayRemove([uid])
                          : FieldValue.arrayUnion([uid]),
                    });
                    if (!liked && !mine) {
                      sendNotification(
                        id: 'like_${doc.id}_$uid',
                        toUid: authorUid,
                        type: 'like',
                        postId: doc.id,
                      );
                    }
                  },
                  icon: Icon(
                    liked ? Icons.favorite : Icons.favorite_border,
                    color: liked ? Colors.red : null,
                  ),
                ),
                TextButton(
                  onPressed: likes.isEmpty
                      ? null
                      : () => showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            builder: (_) => LikesSheet(likes),
                          ),
                  child: Text('${likes.length} j’aime'),
                ),
                TextButton.icon(
                  onPressed: () => showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => CommentsSheet(doc.reference, authorUid),
                  ),
                  icon: const Icon(Icons.chat_bubble_outline, size: 18),
                  label: Text(
                    nComments <= 1
                        ? '$nComments commentaire'
                        : '$nComments commentaires',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class LikesSheet extends StatelessWidget {
  final List<String> uids;
  const LikesSheet(this.uids, {super.key});

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser!.uid;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.5,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              'J’aime (${uids.length})',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
          ),
          Expanded(
            child: ValueListenableBuilder<Map<String, Map<String, dynamic>>>(
              valueListenable: profilesById,
              builder: (context, profiles, _) {
                final blocked = blockedUsers.value;
                final ids = uids.where((u) => !blocked.containsKey(u)).toList();
                return ListView(
                  children: [
                    for (final id in ids)
                      ListTile(
                        leading: UserAvatar(
                          uid: id,
                          name: (profiles[id]?['name'] ?? '?') as String,
                        ),
                        title: Text(
                          id == me
                              ? '${profiles[id]?['name'] ?? 'Toi'} (toi)'
                              : (profiles[id]?['name'] ?? 'Utilisateur') as String,
                        ),
                        subtitle: id == me ? null : Text(presenceText(profiles[id])),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class CommentsSheet extends StatefulWidget {
  final DocumentReference<Map<String, dynamic>> post;
  final String postUid;
  const CommentsSheet(this.post, this.postUid, {super.key});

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
    sendNotification(
      id: 'comment_${widget.post.id}_${user.uid}_${DateTime.now().millisecondsSinceEpoch}',
      toUid: widget.postUid,
      type: 'comment',
      postId: widget.post.id,
      text: text,
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser!.uid;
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
                          final n = (d['name'] ?? 'Anonyme') as String;
                          return ListTile(
                            leading: UserAvatar(
                              uid: (d['uid'] ?? '') as String,
                              name: n,
                            ),
                            title: Text(d['uid'] == me ? '$n (toi)' : n),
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

class ComposePage extends StatefulWidget {
  const ComposePage({super.key});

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
      if (mounted) Navigator.of(context).pop();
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
    return SubPage(
      title: 'Nouvelle publication',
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
    );
  }
}

// ---------------------------------------------------------------------------
// Personnes : qui est en ligne
// ---------------------------------------------------------------------------

class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key});

  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _details(String uid, String name, Map<String, dynamic> p) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            UserAvatar(uid: uid, name: name, radius: 36),
            const SizedBox(height: 12),
            Text(name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            Text(presenceText(p)),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ChatPage(otherUid: uid, otherName: name),
                  ),
                );
              },
              icon: const Icon(Icons.chat_bubble_outline),
              label: const Text('Envoyer un message'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                confirmBlock(context, uid, name);
              },
              icon: const Icon(Icons.block),
              label: const Text('Bloquer'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser!.uid;
    final pad = const EdgeInsets.only(bottom: 90) + MediaQuery.of(context).padding;
    return ListenableBuilder(
      listenable: Listenable.merge([profilesById, blockedUsers]),
      builder: (context, _) {
        final blocked = blockedUsers.value;
        final entries = profilesById.value.entries
            .where((e) => e.key != me && !blocked.containsKey(e.key))
            .toList()
          ..sort((a, b) {
            final oa = isOnline(a.value) ? 0 : 1;
            final ob = isOnline(b.value) ? 0 : 1;
            if (oa != ob) return oa.compareTo(ob);
            return ((a.value['name'] ?? '') as String)
                .toLowerCase()
                .compareTo(((b.value['name'] ?? '') as String).toLowerCase());
          });
        final online = entries.where((e) => isOnline(e.value)).length;
        return ListView(
          padding: pad,
          children: [
            PageHeader(
              title: 'Personnes',
              subtitle: '$online en ligne sur ${entries.length}',
            ),
            if (entries.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Personne d’autre pour l’instant. Invite tes proches depuis Vous > Inviter un proche.',
                  textAlign: TextAlign.center,
                ),
              )
            else
              GlassCard(
                child: Column(
                  children: [
                    for (final e in entries)
                      ListTile(
                        leading: UserAvatar(
                          uid: e.key,
                          name: (e.value['name'] ?? '?') as String,
                        ),
                        title: Text((e.value['name'] ?? 'Utilisateur') as String),
                        subtitle: Text(
                          presenceText(e.value),
                          style: TextStyle(
                            color: isOnline(e.value) ? const Color(0xFF16A34A) : null,
                          ),
                        ),
                        onTap: () => _details(
                          e.key,
                          (e.value['name'] ?? 'Utilisateur') as String,
                          e.value,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Alertes
// ---------------------------------------------------------------------------

class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final pad = const EdgeInsets.only(bottom: 90) + MediaQuery.of(context).padding;
    return ListenableBuilder(
      listenable: Listenable.merge([notifDocs, blockedUsers, settings]),
      builder: (context, _) {
        final blocked = blockedUsers.value;
        final docs = notifDocs.value
            .where((d) => !blocked.containsKey(d.data()['fromUid']))
            .toList();
        final unread = docs.where((d) => d.data()['read'] != true).toList();
        return ListView(
          padding: pad,
          children: [
            PageHeader(
              title: 'Alertes',
              actions: [
                if (unread.isNotEmpty)
                  TextButton(
                    onPressed: () {
                      for (final d in unread) {
                        d.reference.update({'read': true});
                      }
                    },
                    child: const Text('Tout lire'),
                  ),
              ],
            ),
            if (docs.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Rien pour l’instant. Tu seras prévenu quand quelqu’un aime ou commente tes publications.',
                  textAlign: TextAlign.center,
                ),
              )
            else
              GlassCard(
                child: Column(
                  children: [
                    for (final d in docs)
                      Builder(builder: (context) {
                        final m = d.data();
                        final from = (m['fromName'] ?? 'Quelqu’un') as String;
                        final isLike = m['type'] == 'like';
                        final isNew = m['read'] != true;
                        return ListTile(
                          leading: UserAvatar(
                            uid: (m['fromUid'] ?? '') as String,
                            name: from,
                          ),
                          title: Text(
                            isLike
                                ? '$from a aimé ta publication'
                                : '$from a commenté : « ${m['text'] ?? ''} »',
                            style: TextStyle(
                              fontWeight: isNew ? FontWeight.w700 : FontWeight.w400,
                            ),
                          ),
                          subtitle: Text(_ago(m['createdAt'])),
                          trailing: isNew
                              ? Icon(
                                  Icons.circle,
                                  size: 10,
                                  color: Theme.of(context).colorScheme.primary,
                                )
                              : null,
                          onTap: () {
                            if (isNew) d.reference.update({'read': true});
                          },
                        );
                      }),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Vous : menu des réglages
// ---------------------------------------------------------------------------

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser!;
    final name = user.displayName ?? 'Anonyme';
    final pad = const EdgeInsets.only(bottom: 90) + MediaQuery.of(context).padding;

    void open(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

    Widget tile(IconData icon, String title, VoidCallback onTap) => ListTile(
          leading: Icon(icon),
          title: Text(title),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        );
    const divider = Divider(height: 1, indent: 56);

    return ListView(
      padding: pad,
      children: [
        const PageHeader(title: 'Vous'),
        GlassCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                UserAvatar(uid: user.uid, name: name, radius: 32, dot: false),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                      ),
                      Text(user.email ?? ''),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: 'Modifier mon nom',
                  onPressed: () => open(const AccountPage()),
                ),
              ],
            ),
          ),
        ),
        GlassCard(
          child: Column(
            children: [
              tile(Icons.key_outlined, 'Compte', () => open(const AccountPage())),
              divider,
              tile(Icons.lock_outline, 'Confidentialité', () => open(const PrivacyPage())),
              divider,
              tile(Icons.palette_outlined, 'Apparence', () => open(const AppearancePage())),
              divider,
              tile(Icons.notifications_none, 'Notifications',
                  () => open(const NotifSettingsPage())),
              divider,
              tile(Icons.swap_vert, 'Stockage et données', () => open(const DataPage())),
            ],
          ),
        ),
        GlassCard(
          child: Column(
            children: [
              tile(Icons.help_outline, 'Aide et commentaires', () {
                showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Aide et commentaires'),
                    content: const Text(
                      'Mboka est en version de test. Dis à la personne qui t’a invité ce qui manque ou ne marche pas : ça nous aide beaucoup.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('OK'),
                      ),
                    ],
                  ),
                );
              }),
              divider,
              tile(Icons.favorite_border, 'Inviter un proche', () async {
                await Clipboard.setData(const ClipboardData(text: kAppLink));
                if (context.mounted) {
                  _snack(context, 'Lien copié : colle-le dans WhatsApp ou un SMS.');
                }
              }),
            ],
          ),
        ),
        GlassCard(
          child: ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Se déconnecter'),
            onTap: signOutNow,
          ),
        ),
      ],
    );
  }
}

class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  late final TextEditingController _name =
      TextEditingController(text: FirebaseAuth.instance.currentUser?.displayName ?? '');
  bool _busy = false;

  Future<void> _save() async {
    final n = _name.text.trim();
    if (n.isEmpty) {
      _snack(context, 'Entre un nom.');
      return;
    }
    final user = FirebaseAuth.instance.currentUser!;
    setState(() => _busy = true);
    try {
      await user.updateDisplayName(n);
      await user.reload();
      await FirebaseFirestore.instance
          .collection('profiles')
          .doc(user.uid)
          .set({'name': n}, SetOptions(merge: true));
      if (mounted) _snack(context, 'Nom enregistré.');
    } catch (_) {
      if (mounted) _snack(context, 'Enregistrement impossible.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser!;
    return SubPage(
      title: 'Compte',
      children: [
        TextField(
          controller: _name,
          maxLength: 40,
          decoration: const InputDecoration(
            labelText: 'Ton nom',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Tes anciennes publications gardent l’ancien nom.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('Enregistrer'),
          ),
        ),
        const SizedBox(height: 24),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.mail_outline),
          title: const Text('Adresse e-mail'),
          subtitle: Text(user.email ?? ''),
        ),
        const SizedBox(height: 24),
        TextButton.icon(
          onPressed: () => deleteAccount(context),
          icon: Icon(Icons.delete_forever, color: Theme.of(context).colorScheme.error),
          label: Text(
            'Supprimer mon compte',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
  }
}

class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([settings, blockedUsers]),
      builder: (context, _) {
        final blocked = blockedUsers.value;
        return SubPage(
          title: 'Confidentialité',
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Afficher quand je suis en ligne'),
              subtitle: const Text(
                'Les autres voient une pastille verte et ta dernière connexion.',
              ),
              value: settings.showOnline,
              onChanged: (v) {
                settings.setShowOnline(v);
                setPresence(true);
              },
            ),
            const SizedBox(height: 16),
            const Text(
              'Utilisateurs bloqués',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
            if (blocked.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Tu n’as bloqué personne.'),
              ),
            for (final e in blocked.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(e.value),
                trailing: TextButton(
                  onPressed: () => FirebaseFirestore.instance
                      .collection('users')
                      .doc(FirebaseAuth.instance.currentUser!.uid)
                      .update({'blocked.${e.key}': FieldValue.delete()}),
                  child: const Text('Débloquer'),
                ),
              ),
          ],
        );
      },
    );
  }
}

class NotifSettingsPage extends StatelessWidget {
  const NotifSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => SubPage(
        title: 'Notifications',
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Alertes dans l’appli'),
            subtitle: const Text('Pastille rouge quand on aime ou commente tes publications.'),
            value: settings.notifs,
            onChanged: settings.setNotifs,
          ),
          const SizedBox(height: 12),
          Text(
            'Les notifications quand l’appli est fermée ne sont pas encore disponibles.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class DataPage extends StatelessWidget {
  const DataPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => SubPage(
        title: 'Stockage et données',
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Économiseur de données'),
            subtitle: const Text('Charge des photos plus légères pour consommer moins de données mobiles.'),
            value: settings.saver,
            onChanged: settings.setSaver,
          ),
        ],
      ),
    );
  }
}

class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final onSurface = Theme.of(context).colorScheme.onSurface;
        const title = TextStyle(fontWeight: FontWeight.w700, fontSize: 16);
        return SubPage(
          title: 'Apparence',
          children: [
            const Text('Thème', style: title),
            const SizedBox(height: 8),
            SegmentedButton<ThemeMode>(
              segments: const [
                ButtonSegment(value: ThemeMode.system, label: Text('Auto')),
                ButtonSegment(value: ThemeMode.light, label: Text('Clair')),
                ButtonSegment(value: ThemeMode.dark, label: Text('Sombre')),
              ],
              selected: {settings.themeMode},
              onSelectionChanged: (s) => settings.setThemeMode(s.first),
            ),
            const SizedBox(height: 4),
            Text(
              '« Auto » suit le réglage de ton téléphone.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            const Text('Couleur principale', style: title),
            const SizedBox(height: 12),
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (var i = 0; i < kAccentColors.length; i++)
                  Tooltip(
                    message: kAccentNames[i],
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => settings.setAccent(i),
                      child: Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: kAccentColors[i],
                          shape: BoxShape.circle,
                          border: settings.accentIndex == i
                              ? Border.all(color: onSurface, width: 3)
                              : null,
                        ),
                        child: settings.accentIndex == i
                            ? const Icon(Icons.check, color: Colors.white)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Interface transparente', style: title),
              subtitle: const Text(
                'Effet verre dépoli sur les cartes et les barres. Désactive-le si ton téléphone est lent.',
              ),
              value: settings.glass,
              onChanged: settings.setGlass,
            ),
          ],
        );
      },
    );
  }
}


// ---------------------------------------------------------------------------
// Discussions privées
// ---------------------------------------------------------------------------

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String _chatTime(dynamic ts) {
  if (ts is! Timestamp) return '';
  final t = ts.toDate();
  final now = DateTime.now();
  final diff = DateTime(now.year, now.month, now.day)
      .difference(DateTime(t.year, t.month, t.day))
      .inDays;
  if (diff == 0) return _hm(t);
  if (diff == 1) return 'hier';
  return '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}';
}

String? _otherUid(Map<String, dynamic> m, String me) {
  for (final u in List<String>.from(m['members'] ?? [])) {
    if (u != me) return u;
  }
  return null;
}

String _personName(String uid, [Map<String, dynamic>? chat]) {
  final fromProfile = profilesById.value[uid]?['name'];
  if (fromProfile is String && fromProfile.isNotEmpty) return fromProfile;
  final fromChat = (chat?['names'] as Map?)?[uid];
  return fromChat?.toString() ?? 'Utilisateur';
}

class _ChatItem {
  final Map<String, dynamic> data;
  final String other;
  final String name;
  _ChatItem(this.data, this.other, this.name);
}

class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key});

  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser!.uid;
    final pad = const EdgeInsets.only(bottom: 90) + MediaQuery.of(context).padding;
    return ListenableBuilder(
      listenable: Listenable.merge([myChats, blockedUsers, profilesById]),
      builder: (context, _) {
        final blocked = blockedUsers.value;
        final items = <_ChatItem>[];
        for (final d in myChats.value) {
          final m = d.data();
          if ((m['lastMessage'] ?? '') == '') continue;
          final other = _otherUid(m, me);
          if (other == null || blocked.containsKey(other)) continue;
          final name = _personName(other, m);
          if (_q.isNotEmpty && !name.toLowerCase().contains(_q.toLowerCase())) {
            continue;
          }
          items.add(_ChatItem(m, other, name));
        }
        items.sort((a, b) => _ms(b.data['lastAt']).compareTo(_ms(a.data['lastAt'])));
        return ListView(
          padding: pad,
          children: [
            PageHeader(
              title: 'Discussions',
              actions: [
                IconButton.filledTonal(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: 'Nouvelle discussion',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const NewChatPage()),
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                onChanged: (v) => setState(() => _q = v),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Rechercher une discussion',
                  filled: true,
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Aucune discussion pour l’instant. Touche le crayon, ou ouvre Personnes, pour écrire à quelqu’un.',
                  textAlign: TextAlign.center,
                ),
              )
            else
              GlassCard(
                child: Column(
                  children: [for (final it in items) _ChatTile(it)],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ChatTile extends StatelessWidget {
  final _ChatItem it;
  const _ChatTile(this.it);

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser!.uid;
    final m = it.data;
    final unread = ((m['unread'] as Map?)?[me] as num?)?.toInt() ?? 0;
    final mineLast = m['lastFrom'] == me;
    return ListTile(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatPage(otherUid: it.other, otherName: it.name),
        ),
      ),
      leading: UserAvatar(uid: it.other, name: it.name, radius: 24),
      title: Text(
        it.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600),
      ),
      subtitle: Text(
        '${mineLast ? 'Toi : ' : ''}${m['lastMessage']}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(_chatTime(m['lastAt']), style: Theme.of(context).textTheme.bodySmall),
          if (unread > 0) ...[
            const SizedBox(height: 4),
            Badge(label: Text('$unread')),
          ],
        ],
      ),
    );
  }
}

class NewChatPage extends StatefulWidget {
  const NewChatPage({super.key});

  @override
  State<NewChatPage> createState() => _NewChatPageState();
}

class _NewChatPageState extends State<NewChatPage> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser!.uid;
    return SubPage(
      title: 'Nouvelle discussion',
      children: [
        TextField(
          onChanged: (v) => setState(() => _q = v),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Rechercher une personne',
            filled: true,
            isDense: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(24),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 12),
        ListenableBuilder(
          listenable: Listenable.merge([profilesById, blockedUsers]),
          builder: (context, _) {
            final blocked = blockedUsers.value;
            final entries = profilesById.value.entries.where((e) {
              if (e.key == me || blocked.containsKey(e.key)) return false;
              final n = (e.value['name'] ?? '') as String;
              return _q.isEmpty || n.toLowerCase().contains(_q.toLowerCase());
            }).toList()
              ..sort((a, b) {
                final oa = isOnline(a.value) ? 0 : 1;
                final ob = isOnline(b.value) ? 0 : 1;
                if (oa != ob) return oa.compareTo(ob);
                return ((a.value['name'] ?? '') as String)
                    .toLowerCase()
                    .compareTo(((b.value['name'] ?? '') as String).toLowerCase());
              });
            if (entries.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Personne à afficher. Invite tes proches à rejoindre Mboka !',
                  textAlign: TextAlign.center,
                ),
              );
            }
            return GlassCard(
              child: Column(
                children: [
                  for (final e in entries)
                    ListTile(
                      leading: UserAvatar(
                        uid: e.key,
                        name: (e.value['name'] ?? '?') as String,
                      ),
                      title: Text((e.value['name'] ?? 'Utilisateur') as String),
                      subtitle: Text(
                        presenceText(e.value),
                        style: TextStyle(
                          color: isOnline(e.value) ? const Color(0xFF16A34A) : null,
                        ),
                      ),
                      onTap: () => Navigator.of(context).pushReplacement(
                        MaterialPageRoute(
                          builder: (_) => ChatPage(
                            otherUid: e.key,
                            otherName: (e.value['name'] ?? 'Utilisateur') as String,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class ChatPage extends StatefulWidget {
  final String otherUid;
  final String otherName;
  const ChatPage({super.key, required this.otherUid, required this.otherName});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late final String _me = FirebaseAuth.instance.currentUser!.uid;
  late final DocumentReference<Map<String, dynamic>> _chat = FirebaseFirestore
      .instance
      .collection('chats')
      .doc(chatIdFor(_me, widget.otherUid));
  late final Future<void> _ready = _ensure();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _msgs = _chat
      .collection('messages')
      .orderBy('createdAt', descending: true)
      .limit(100)
      .snapshots();
  final _ctrl = TextEditingController();
  String? _lastMarked;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _ensure() async {
    final user = FirebaseAuth.instance.currentUser!;
    final ids = [_me, widget.otherUid]..sort();
    await _chat.set({
      'members': ids,
      'names': {
        _me: user.displayName ?? 'Anonyme',
        widget.otherUid: widget.otherName,
      },
    }, SetOptions(merge: true));
    try {
      await _chat.update({'unread.$_me': 0});
    } catch (_) {}
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    _ctrl.clear();
    final batch = FirebaseFirestore.instance.batch();
    batch.set(_chat.collection('messages').doc(), {
      'from': _me,
      'text': text,
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.set(
      _chat,
      {
        'lastMessage': text.length > 80 ? text.substring(0, 80) : text,
        'lastAt': FieldValue.serverTimestamp(),
        'lastFrom': _me,
        'unread': {widget.otherUid: FieldValue.increment(1)},
      },
      SetOptions(merge: true),
    );
    try {
      await batch.commit();
    } catch (_) {
      if (mounted) _snack(context, 'Message non envoyé. Réessaie.');
    }
  }

  Widget _bubble(BuildContext context, Map<String, dynamic> m) {
    final mine = m['from'] == _me;
    final scheme = Theme.of(context).colorScheme;
    final ts = m['createdAt'];
    final time = ts is Timestamp ? _hm(ts.toDate()) : '';
    final fg = mine ? scheme.onPrimary : scheme.onSurface;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          decoration: BoxDecoration(
            color: mine
                ? scheme.primary
                : scheme.surfaceContainerHighest
                    .withValues(alpha: settings.glass ? 0.75 : 1),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(mine ? 16 : 4),
              bottomRight: Radius.circular(mine ? 4 : 16),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(m['text'] ?? '', style: TextStyle(color: fg)),
              const SizedBox(height: 2),
              Text(
                time,
                style: TextStyle(fontSize: 11, color: fg.withValues(alpha: 0.7)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => Scaffold(
          backgroundColor: _bg(),
          appBar: AppBar(
            backgroundColor: settings.glass ? Colors.transparent : null,
            surfaceTintColor: settings.glass ? Colors.transparent : null,
            flexibleSpace: _glassFill(context, 0.35),
            titleSpacing: 0,
            title: Row(
              children: [
                UserAvatar(uid: widget.otherUid, name: widget.otherName, radius: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: ListenableBuilder(
                    listenable: profilesById,
                    builder: (context, _) {
                      final p = profilesById.value[widget.otherUid];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.otherName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16),
                          ),
                          Text(
                            presenceText(p),
                            style: TextStyle(
                              fontSize: 12,
                              color: isOnline(p) ? const Color(0xFF16A34A) : null,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
            actions: [
              PopupMenuButton<String>(
                tooltip: 'Options',
                onSelected: (v) async {
                  if (v == 'block') {
                    await confirmBlock(context, widget.otherUid, widget.otherName);
                    if (mounted &&
                        blockedUsers.value.containsKey(widget.otherUid)) {
                      Navigator.of(context).pop();
                    }
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'block',
                    child: Text('Bloquer cet utilisateur'),
                  ),
                ],
              ),
            ],
          ),
          body: FutureBuilder<void>(
            future: _ready,
            builder: (context, ready) {
              if (ready.hasError) {
                return const Center(
                  child: Text('Impossible d’ouvrir la discussion.'),
                );
              }
              if (ready.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              return Column(
                children: [
                  Expanded(
                    child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                      stream: _msgs,
                      builder: (context, snap) {
                        if (snap.hasError) {
                          return const Center(
                            child: Text('Impossible de charger les messages.'),
                          );
                        }
                        if (!snap.hasData) {
                          return const Center(child: CircularProgressIndicator());
                        }
                        final docs = snap.data!.docs;
                        if (docs.isEmpty) {
                          return const Center(child: Text('Dis bonjour 👋'));
                        }
                        final first = docs.first;
                        if (first.data()['from'] != _me && _lastMarked != first.id) {
                          _lastMarked = first.id;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            _chat.update({'unread.$_me': 0}).catchError((_) {});
                          });
                        }
                        return ListView.builder(
                          reverse: true,
                          padding: const EdgeInsets.all(12),
                          itemCount: docs.length,
                          itemBuilder: (_, i) => _bubble(context, docs[i].data()),
                        );
                      },
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _ctrl,
                              maxLines: 1,
                              maxLength: 2000,
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _send(),
                              decoration: InputDecoration(
                                hintText: 'Écrire un message',
                                counterText: '',
                                filled: true,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                  borderSide: BorderSide.none,
                                ),
                              ),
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
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
