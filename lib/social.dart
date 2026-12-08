import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'main.dart';

final _db = FirebaseFirestore.instance;
User get _user => FirebaseAuth.instance.currentUser!;

void _msg(BuildContext c, String t) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t)));

String _when(dynamic ts) {
  if (ts is! Timestamp) return 'à l’instant';
  final d = DateTime.now().difference(ts.toDate());
  if (d.inMinutes < 1) return 'à l’instant';
  if (d.inMinutes < 60) return '${d.inMinutes} min';
  if (d.inHours < 24) return '${d.inHours} h';
  return '${d.inDays} j';
}

int _ms(dynamic ts) => ts is Timestamp ? ts.millisecondsSinceEpoch : 1 << 50;

/// Envoie une notification à quelqu'un d'autre.
Future<void> notify(String toUid, String text) async {
  if (toUid == _user.uid) return;
  try {
    await _db.collection('notifications').add({
      'to': toUid,
      'text': '${_user.displayName ?? 'Quelqu’un'} $text',
      'read': false,
      'createdAt': FieldValue.serverTimestamp(),
    });
  } catch (_) {}
}

// ---------------------------------------------------------------------------
// Stories (visibles par tous pendant 24 h)
// ---------------------------------------------------------------------------

class StoriesBar extends StatelessWidget {
  const StoriesBar({super.key});

  Future<void> _add(BuildContext c) async {
    final f = await ImagePicker()
        .pickImage(source: ImageSource.gallery, imageQuality: 80);
    if (f == null) return;
    try {
      final url = await uploadPhoto(f);
      await _db.collection('stories').add({
        'uid': _user.uid,
        'name': _user.displayName ?? 'Moi',
        'url': url,
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      if (c.mounted) _msg(c, 'Story non publiée. Réessaie.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: 104,
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db
            .collection('stories')
            .orderBy('createdAt', descending: true)
            .limit(100)
            .snapshots(),
        builder: (context, snap) {
          final cut = DateTime.now().subtract(const Duration(hours: 24));
          final by = <String, List<Map<String, dynamic>>>{};
          for (final d in snap.data?.docs ?? const []) {
            final m = d.data();
            final ts = m['createdAt'];
            if (ts is Timestamp && ts.toDate().isBefore(cut)) continue;
            if (blockedUsers.value.containsKey(m['uid'])) continue;
            by.putIfAbsent(m['uid'] as String, () => []).insert(0, m);
          }
          final uids = by.keys.toList();
          return ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: uids.length + 1,
            itemBuilder: (_, i) {
              if (i == 0) {
                return _bubble(
                  context,
                  'Ma story',
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: accent.withValues(alpha: 0.15),
                    child: Icon(Icons.add_a_photo_outlined, color: accent),
                  ),
                  () => _add(context),
                  false,
                );
              }
              final items = by[uids[i - 1]]!;
              final name = items.first['name'] as String? ?? '';
              return _bubble(
                context,
                name,
                PresenceAvatar(uid: uids[i - 1], name: name, radius: 28),
                () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => StoryViewer(items: items)),
                ),
                true,
              );
            },
          );
        },
      ),
    );
  }

  Widget _bubble(BuildContext context, String label, Widget avatar,
      VoidCallback onTap, bool ring) {
    final accent = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: ring ? Border.all(color: accent, width: 2.5) : null,
              ),
              child: avatar,
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: 66,
              child: Text(label,
                  maxLines: 1,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }
}

class StoryViewer extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  const StoryViewer({super.key, required this.items});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${items.first['name'] ?? ''} · ${_when(items.last['createdAt'])}'),
      ),
      body: PageView.builder(
        itemCount: items.length,
        itemBuilder: (_, i) => Center(
          child: Image.network(
            lightUrl(items[i]['url'] as String),
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const Text('Image indisponible',
                style: TextStyle(color: Colors.white)),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Chaînes : tout le monde peut en créer, suivre et lire
// ---------------------------------------------------------------------------

class ChannelsPage extends StatelessWidget {
  const ChannelsPage({super.key});

  Future<void> _create(BuildContext context) async {
    final name = TextEditingController();
    final desc = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Nouvelle chaîne'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: name,
              maxLength: 40,
              decoration: const InputDecoration(labelText: 'Nom')),
          TextField(
              controller: desc,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Description')),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Créer')),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    try {
      await _db.collection('channels').add({
        'name': name.text.trim(),
        'desc': desc.text.trim(),
        'owner': _user.uid,
        'ownerName': _user.displayName ?? '',
        'followers': [_user.uid],
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      if (context.mounted) _msg(context, 'Création impossible.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
          backgroundColor: Colors.transparent, title: const Text('Chaînes')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _create(context),
        icon: const Icon(Icons.campaign),
        label: const Text('Créer'),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db.collection('channels').limit(100).snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final docs = snap.data!.docs.toList()
            ..sort((a, b) => ((b.data()['followers'] as List?)?.length ?? 0)
                .compareTo((a.data()['followers'] as List?)?.length ?? 0));
          if (docs.isEmpty) {
            return const Center(child: Text('Aucune chaîne. Crée la première !'));
          }
          return ListView.builder(
            padding: const EdgeInsets.only(bottom: 90),
            itemCount: docs.length,
            itemBuilder: (_, i) {
              final d = docs[i];
              final m = d.data();
              final f = List<String>.from(m['followers'] ?? const []);
              final following = f.contains(_user.uid);
              return ListTile(
                leading: const CircleAvatar(child: Icon(Icons.campaign)),
                title: Text(m['name'] ?? ''),
                subtitle: Text('${f.length} abonné(s) · ${m['desc'] ?? ''}',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: OutlinedButton(
                  onPressed: () {
                    d.reference.update({
                      'followers': following
                          ? FieldValue.arrayRemove([_user.uid])
                          : FieldValue.arrayUnion([_user.uid]),
                    });
                    if (!following) {
                      notify(m['owner'] as String, 'suit ta chaîne ${m['name']}');
                    }
                  },
                  child: Text(following ? 'Suivi' : 'Suivre'),
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => ChannelPage(doc: d)),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class ChannelPage extends StatefulWidget {
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  const ChannelPage({super.key, required this.doc});

  @override
  State<ChannelPage> createState() => _ChannelPageState();
}

class _ChannelPageState extends State<ChannelPage> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    final t = _ctrl.text.trim();
    if (t.isEmpty) return;
    _ctrl.clear();
    await widget.doc.reference.collection('posts').add({
      'text': t,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.doc.data();
    final owner = m['owner'] == _user.uid;
    return Scaffold(
      appBar: AppBar(title: Text(m['name'] ?? 'Chaîne')),
      body: Column(children: [
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: widget.doc.reference
                .collection('posts')
                .orderBy('createdAt', descending: true)
                .limit(100)
                .snapshots(),
            builder: (context, snap) {
              final docs = snap.data?.docs ?? [];
              if (docs.isEmpty) {
                return const Center(child: Text('Aucun message pour l’instant.'));
              }
              return ListView.builder(
                reverse: true,
                padding: const EdgeInsets.all(12),
                itemCount: docs.length,
                itemBuilder: (_, i) => Card(
                  child: ListTile(
                    title: Text(docs[i].data()['text'] ?? ''),
                    subtitle: Text(_when(docs[i].data()['createdAt'])),
                  ),
                ),
              );
            },
          ),
        ),
        if (owner)
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    decoration: const InputDecoration(
                        hintText: 'Diffuser un message', filled: true),
                    onSubmitted: (_) => _post(),
                  ),
                ),
                IconButton.filled(
                    onPressed: _post, icon: const Icon(Icons.send)),
              ]),
            ),
          ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Appels : historique + lancement (la voix/vidéo en direct reste à brancher)
// ---------------------------------------------------------------------------

Future<void> startCall(
    BuildContext context, String uid, String name, bool video) async {
  try {
    await _db.collection('calls').add({
      'members': [_user.uid, uid],
      'from': _user.uid,
      'fromName': _user.displayName ?? '',
      'to': uid,
      'toName': name,
      'video': video,
      'createdAt': FieldValue.serverTimestamp(),
    });
    notify(uid, video ? 't’appelle en vidéo' : 't’appelle');
  } catch (_) {}
  if (context.mounted) {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CallScreen(uid: uid, name: name, video: video)));
  }
}

class CallScreen extends StatelessWidget {
  final String uid, name;
  final bool video;
  const CallScreen(
      {super.key, required this.uid, required this.name, required this.video});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF101614),
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            Column(children: [
              PresenceAvatar(uid: uid, name: name, radius: 56),
              const SizedBox(height: 16),
              Text(name,
                  style: const TextStyle(color: Colors.white, fontSize: 26)),
              const SizedBox(height: 6),
              Text(video ? 'Appel vidéo…' : 'Appel…',
                  style: const TextStyle(color: Colors.white70)),
              PresenceText(uid),
            ]),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                'Le son et la vidéo en direct seront actifs une fois le service d’appel (Agora, LiveKit…) branché.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white38, fontSize: 12),
              ),
            ),
            FloatingActionButton(
              backgroundColor: Colors.red,
              onPressed: () => Navigator.of(context).pop(),
              child: const Icon(Icons.call_end, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}

class CallsPage extends StatelessWidget {
  const CallsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
          backgroundColor: Colors.transparent, title: const Text('Appels')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const _PickContactPage())),
        child: const Icon(Icons.add_call),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db
            .collection('calls')
            .where('members', arrayContains: _user.uid)
            .limit(100)
            .snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final docs = snap.data!.docs.toList()
            ..sort((a, b) =>
                _ms(b.data()['createdAt']).compareTo(_ms(a.data()['createdAt'])));
          if (docs.isEmpty) {
            return const Center(child: Text('Aucun appel. Appuie sur + pour appeler.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.only(bottom: 90),
            itemCount: docs.length,
            itemBuilder: (_, i) {
              final m = docs[i].data();
              final out = m['from'] == _user.uid;
              final uid = (out ? m['to'] : m['from']) as String;
              final name = (out ? m['toName'] : m['fromName']) as String? ?? '';
              final video = m['video'] == true;
              return ListTile(
                leading: PresenceAvatar(uid: uid, name: name, radius: 22),
                title: Text(name),
                subtitle: Row(children: [
                  Icon(out ? Icons.call_made : Icons.call_received,
                      size: 14, color: out ? Colors.green : Colors.blue),
                  const SizedBox(width: 4),
                  Text(_when(m['createdAt'])),
                ]),
                trailing: IconButton(
                  icon: Icon(video ? Icons.videocam : Icons.call),
                  onPressed: () => startCall(context, uid, name, video),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _PickContactPage extends StatelessWidget {
  const _PickContactPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Appeler')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db.collection('profiles').limit(200).snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final docs = snap.data!.docs
              .where((d) =>
                  d.id != _user.uid && !blockedUsers.value.containsKey(d.id))
              .toList();
          return ListView.builder(
            itemCount: docs.length,
            itemBuilder: (_, i) {
              final name = docs[i].data()['name'] as String? ?? 'Utilisateur';
              return ListTile(
                leading: PresenceAvatar(uid: docs[i].id, name: name, radius: 22),
                title: Text(name),
                subtitle: PresenceText(docs[i].id),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      icon: const Icon(Icons.call),
                      onPressed: () =>
                          startCall(context, docs[i].id, name, false)),
                  IconButton(
                      icon: const Icon(Icons.videocam),
                      onPressed: () =>
                          startCall(context, docs[i].id, name, true)),
                ]),
              );
            },
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Notifications
// ---------------------------------------------------------------------------

class NotifBell extends StatelessWidget {
  const NotifBell({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _db
          .collection('notifications')
          .where('to', isEqualTo: _user.uid)
          .where('read', isEqualTo: false)
          .snapshots(),
      builder: (context, snap) {
        final n = snap.data?.docs.length ?? 0;
        return IconButton(
          tooltip: 'Notifications',
          icon: Badge(
            isLabelVisible: n > 0,
            label: Text('$n'),
            child: const Icon(Icons.notifications_outlined),
          ),
          onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const NotificationsPage())),
        );
      },
    );
  }
}

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  @override
  void dispose() {
    _markRead();
    super.dispose();
  }

  Future<void> _markRead() async {
    try {
      final q = await _db
          .collection('notifications')
          .where('to', isEqualTo: _user.uid)
          .where('read', isEqualTo: false)
          .get();
      final b = _db.batch();
      for (final d in q.docs) {
        b.update(d.reference, {'read': true});
      }
      await b.commit();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db
            .collection('notifications')
            .where('to', isEqualTo: _user.uid)
            .limit(100)
            .snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final docs = snap.data!.docs.toList()
            ..sort((a, b) =>
                _ms(b.data()['createdAt']).compareTo(_ms(a.data()['createdAt'])));
          if (docs.isEmpty) {
            return const Center(child: Text('Aucune notification.'));
          }
          return ListView.builder(
            itemCount: docs.length,
            itemBuilder: (_, i) {
              final m = docs[i].data();
              return ListTile(
                leading: const CircleAvatar(child: Icon(Icons.notifications)),
                title: Text(m['text'] ?? ''),
                subtitle: Text(_when(m['createdAt'])),
              );
            },
          );
        },
      ),
    );
  }
}
