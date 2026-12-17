import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const YugasDiaryApp());
}

const MethodChannel kSystemChannel = MethodChannel('com.fixrservice.yugas_diary/system');

const List<String> kDefaultFolders = [
  'Personal',
  'Accounts & Logins',
  'Work & Business',
  'Ideas',
  'Daily',
];

class DiaryEntry {
  final String id;
  String title;
  String content;
  String folder;
  String lang;
  String reminderNote;
  String? reminderIso;
  bool pinned;
  String createdAt;
  String updatedAt;

  DiaryEntry({
    required this.id,
    required this.title,
    required this.content,
    required this.folder,
    required this.lang,
    required this.reminderNote,
    this.reminderIso,
    this.pinned = false,
    required this.createdAt,
    required this.updatedAt,
  });

  DateTime? get reminderDate =>
      (reminderIso != null && reminderIso!.isNotEmpty) ? DateTime.tryParse(reminderIso!) : null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'content': content,
        'folder': folder,
        'lang': lang,
        'reminderNote': reminderNote,
        'reminderIso': reminderIso ?? '',
        'pinned': pinned,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  factory DiaryEntry.fromJson(Map<String, dynamic> j) => DiaryEntry(
        id: j['id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString(),
        title: j['title']?.toString() ?? '',
        content: j['content']?.toString() ?? '',
        folder: (j['folder']?.toString().isNotEmpty == true) ? j['folder'].toString() : 'Personal',
        lang: (j['lang']?.toString().isNotEmpty == true) ? j['lang'].toString() : 'ta-IN',
        reminderNote: j['reminderNote']?.toString() ?? '',
        reminderIso: (j['reminderIso']?.toString().isNotEmpty == true) ? j['reminderIso'].toString() : null,
        pinned: j['pinned'] == true,
        createdAt: j['createdAt']?.toString() ?? '',
        updatedAt: j['updatedAt']?.toString() ?? '',
      );
}

String formatDateTimeLabel(DateTime n) {
  final hh = n.hour > 12 ? n.hour - 12 : (n.hour == 0 ? 12 : n.hour);
  final am = n.hour >= 12 ? 'PM' : 'AM';
  final mm = n.minute.toString().padLeft(2, '0');
  return '${n.day.toString().padLeft(2, '0')}/${n.month.toString().padLeft(2, '0')}/${n.year} • $hh:$mm $am';
}

Future<bool> triggerNativeAlarm(BuildContext context, DateTime dt, String label) async {
  try {
    await kSystemChannel.invokeMethod('setAlarm', {
      'hour': dt.hour,
      'minute': dt.minute,
      'message': label.isEmpty ? "Yuga's Diary Reminder" : label,
    });
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('⏰ Alarm திறக்க முடியவில்லை: $e')),
      );
    }
    return false;
  }
}

Future<bool> triggerNativeCalendarEvent(
  BuildContext context,
  DateTime dt,
  String title,
  String description,
) async {
  try {
    final start = dt.millisecondsSinceEpoch;
    final end = dt.add(const Duration(minutes: 30)).millisecondsSinceEpoch;
    await kSystemChannel.invokeMethod('addCalendarEvent', {
      'title': title.isEmpty ? "Yuga's Diary Reminder" : title,
      'description': description,
      'startMillis': start,
      'endMillis': end,
    });
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('📅 Calendar திறக்க முடியவில்லை: $e')),
      );
    }
    return false;
  }
}

class YugasDiaryApp extends StatefulWidget {
  const YugasDiaryApp({super.key});

  @override
  State<YugasDiaryApp> createState() => _YugasDiaryAppState();
}

class _YugasDiaryAppState extends State<YugasDiaryApp> {
  bool _isDark = true;

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() => _isDark = prefs.getBool('yd_dark') ?? true);
  }

  Future<void> _toggleTheme() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() => _isDark = !_isDark);
    await prefs.setBool('yd_dark', _isDark);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "Yuga's Diary",
      debugShowCheckedModeBanner: false,
      themeMode: _isDark ? ThemeMode.dark : ThemeMode.light,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF2563EB),
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF1F5F9),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF3B82F6),
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF090D16),
      ),
      home: DiaryHomePage(isDark: _isDark, onToggleTheme: _toggleTheme),
    );
  }
}

class DiaryHomePage extends StatefulWidget {
  final bool isDark;
  final VoidCallback onToggleTheme;

  const DiaryHomePage({super.key, required this.isDark, required this.onToggleTheme});

  @override
  State<DiaryHomePage> createState() => _DiaryHomePageState();
}

class _DiaryHomePageState extends State<DiaryHomePage> {
  static const String _entriesKey = 'yugas_diary_entries_v1';
  static const String _foldersKey = 'yugas_diary_folders_v1';
  static const String _pinKey = 'yugas_diary_pin_v1';

  final FlutterTts _tts = FlutterTts();
  final TextEditingController _searchCtrl = TextEditingController();

  List<DiaryEntry> _entries = [];
  List<String> _folders = List.from(kDefaultFolders);
  String _selectedFolder = 'All';
  String _searchQuery = '';
  String _savedPin = '';
  bool _unlocked = true;
  bool _speaking = false;

  @override
  void initState() {
    super.initState();
    _tts.setCompletionHandler(() {
      if (mounted) setState(() => _speaking = false);
    });
    _loadData();
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getString(_pinKey) ?? '';
    final savedFolders = prefs.getStringList(_foldersKey);
    final raw = prefs.getString(_entriesKey);
    List<DiaryEntry> loaded = [];
    if (raw != null && raw.isNotEmpty) {
      final list = jsonDecode(raw) as List<dynamic>;
      loaded = list.map((e) => DiaryEntry.fromJson(e as Map<String, dynamic>)).toList();
    }
    setState(() {
      _folders = (savedFolders != null && savedFolders.isNotEmpty)
          ? savedFolders
          : List.from(kDefaultFolders);
      _entries = loaded;
      _savedPin = pin;
      _unlocked = pin.isEmpty;
    });
  }

  Future<void> _persistEntries() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_entriesKey, jsonEncode(_entries.map((e) => e.toJson()).toList()));
  }

  Future<void> _persistFolders() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_foldersKey, _folders);
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _addFolderDialog() async {
    final ctrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('📁 Create New Folder'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'எ.கா. Clients, Passwords, Goals',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              if (!_folders.contains(name)) {
                setState(() {
                  _folders.add(name);
                  _selectedFolder = name;
                });
                await _persistFolders();
              }
              if (ctx.mounted) Navigator.pop(ctx);
              _toast('📁 "$name" folder உருவாகிவிட்டது!');
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  Future<void> _openEditor({DiaryEntry? existing}) async {
    final result = await Navigator.push<DiaryEntry>(
      context,
      MaterialPageRoute(
        builder: (_) => NoteEditorPage(
          folders: _folders,
          initialFolder: existing?.folder ?? (_selectedFolder == 'All' ? _folders.first : _selectedFolder),
          existing: existing,
        ),
      ),
    );
    if (result == null) return;
    setState(() {
      final idx = _entries.indexWhere((e) => e.id == result.id);
      if (idx != -1) {
        _entries[idx] = result;
        _toast('✅ குறிப்பு Update ஆகிவிட்டது!');
      } else {
        _entries.insert(0, result);
        _toast('📁 "${result.folder}" folder-ல் Save ஆகிவிட்டது!');
      }
      _sortEntries();
    });
    await _persistEntries();
  }

  Future<void> _openReader(DiaryEntry entry) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NoteReaderPage(
          entry: entry,
          onEdit: () async {
            Navigator.pop(context);
            await _openEditor(existing: entry);
          },
          onDelete: () async {
            Navigator.pop(context);
            await _deleteEntry(entry.id);
          },
          onTogglePin: () async {
            setState(() {
              entry.pinned = !entry.pinned;
              _sortEntries();
            });
            await _persistEntries();
          },
        ),
      ),
    );
  }

  void _sortEntries() {
    _entries.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.id.compareTo(a.id);
    });
  }

  Future<void> _deleteEntry(String id) async {
    setState(() => _entries.removeWhere((e) => e.id == id));
    await _persistEntries();
    _toast('🗑️ குறிப்பு நீக்கப்பட்டது');
  }

  Future<void> _togglePin(DiaryEntry e) async {
    setState(() {
      e.pinned = !e.pinned;
      _sortEntries();
    });
    await _persistEntries();
    _toast(e.pinned ? '⭐ Top-ல் Pin செய்யப்பட்டது!' : 'Pin நீக்கப்பட்டது');
  }

  Future<void> _speakToggle(DiaryEntry e) async {
    if (_speaking) {
      await _tts.stop();
      setState(() => _speaking = false);
      return;
    }
    setState(() => _speaking = true);
    await _tts.setLanguage(e.lang);
    await _tts.setSpeechRate(0.48);
    await _tts.speak('${e.title}. ${e.content}');
  }

  Future<void> _showBackupDialog() async {
    final jsonBackup = jsonEncode({
      'folders': _folders,
      'entries': _entries.map((e) => e.toJson()).toList(),
    });
    final restoreCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('💾 Backup & Restore'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ElevatedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: jsonBackup));
                  if (ctx.mounted) Navigator.pop(ctx);
                  _toast('📋 Full Backup (JSON) Clipboard-ல் Copy ஆகிவிட்டது!');
                },
                icon: const Icon(Icons.copy_all),
                label: const Text('Copy Full Backup (JSON)'),
              ),
              const SizedBox(height: 12),
              const Text('பழைய Backup-ஐ Restore செய்ய கீழே paste பண்ணுங்க:', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: restoreCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  hintText: 'Paste JSON backup here...',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ElevatedButton(
            onPressed: () async {
              try {
                final data = jsonDecode(restoreCtrl.text.trim()) as Map<String, dynamic>;
                final fList = (data['folders'] as List<dynamic>? ?? []).map((x) => x.toString()).toList();
                final eList = (data['entries'] as List<dynamic>? ?? [])
                    .map((x) => DiaryEntry.fromJson(x as Map<String, dynamic>))
                    .toList();
                setState(() {
                  if (fList.isNotEmpty) _folders = fList;
                  _entries = eList;
                  _sortEntries();
                });
                await _persistFolders();
                await _persistEntries();
                if (ctx.mounted) Navigator.pop(ctx);
                _toast('✅ ${eList.length} குறிப்புகள் Restore ஆகிவிட்டன!');
              } catch (_) {
                _toast('❌ தவறான Backup code!');
              }
            },
            child: const Text('Restore'),
          ),
        ],
      ),
    );
  }

  Future<void> _showPinDialog() async {
    final pinCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_savedPin.isEmpty ? '🔒 Set 4-Digit PIN' : '🔓 Change / Remove PIN'),
        content: TextField(
          controller: pinCtrl,
          keyboardType: TextInputType.number,
          maxLength: 4,
          obscureText: true,
          decoration: const InputDecoration(
            hintText: '4-digit PIN (empty to remove)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final p = pinCtrl.text.trim();
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString(_pinKey, p);
              setState(() => _savedPin = p);
              if (ctx.mounted) Navigator.pop(ctx);
              _toast(p.isEmpty ? '🔓 PIN Lock நீக்கப்பட்டது' : '🔒 PIN Lock Set ஆகிவிட்டது');
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  int _folderCount(String folder) =>
      folder == 'All' ? _entries.length : _entries.where((e) => e.folder == folder).length;

  @override
  Widget build(BuildContext context) {
    if (!_unlocked) {
      final unlockCtrl = TextEditingController();
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.asset('assets/icon.png', width: 84, height: 84),
                ),
                const SizedBox(height: 14),
                const Text("Yuga's Diary Locked", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 16),
                TextField(
                  controller: unlockCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  obscureText: true,
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'Enter 4-Digit PIN'),
                ),
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: () {
                    if (unlockCtrl.text.trim() == _savedPin) {
                      setState(() => _unlocked = true);
                    } else {
                      _toast('❌ Wrong PIN!');
                    }
                  },
                  child: const Text('Unlock Diary'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final filtered = _entries.where((e) {
      final matchFolder = _selectedFolder == 'All' || e.folder == _selectedFolder;
      if (!matchFolder) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return e.title.toLowerCase().contains(q) ||
          e.content.toLowerCase().contains(q) ||
          e.folder.toLowerCase().contains(q) ||
          e.reminderNote.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset('assets/icon.png', width: 30, height: 30),
            ),
            const SizedBox(width: 8),
            const Text("Yuga's Diary", style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          if (_speaking)
            IconButton(
              tooltip: 'Stop Voice',
              icon: const Icon(Icons.stop_circle, color: Colors.redAccent),
              onPressed: () async {
                await _tts.stop();
                setState(() => _speaking = false);
              },
            ),
          IconButton(
            tooltip: 'Light / Dark Theme',
            icon: Icon(widget.isDark ? Icons.light_mode : Icons.dark_mode),
            onPressed: widget.onToggleTheme,
          ),
          IconButton(tooltip: 'PIN Lock', icon: const Icon(Icons.lock_outline), onPressed: _showPinDialog),
          IconButton(tooltip: 'Backup & Restore', icon: const Icon(Icons.cloud_done_outlined), onPressed: _showBackupDialog),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFF2563EB),
        foregroundColor: Colors.white,
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.mic),
        label: const Text('New Voice Note', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: Column(
        children: [
          // Search Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _searchQuery = v.trim()),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                hintText: 'தேடுங்க (Title, Folder, Notes)...',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                isDense: true,
              ),
            ),
          ),

          // Folder Strip
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                _buildFolderChip('All', Icons.folder_copy_rounded),
                ..._folders.map((f) => _buildFolderChip(f, Icons.folder_rounded)),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: ActionChip(
                    avatar: const Icon(Icons.create_new_folder_outlined, size: 18),
                    label: const Text('New'),
                    onPressed: _addFolderDialog,
                  ),
                ),
              ],
            ),
          ),

          // Compact Notes List (tap card to open full view!)
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.folder_open_rounded, size: 52, color: Colors.grey.shade500),
                          const SizedBox(height: 10),
                          Text(
                            _selectedFolder == 'All'
                                ? 'இன்னும் குறிப்புகள் இல்லை.\nகீழே "+ New Voice Note" அழுத்திப் பேசுங்கள்!'
                                : '"$_selectedFolder" folder-ல் குறிப்புகள் இல்லை.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.grey.shade500),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                    itemCount: filtered.length,
                    itemBuilder: (_, i) {
                      final e = filtered[i];
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => _openReader(e),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF2563EB).withOpacity(0.16),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        '📁 ${e.folder}',
                                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF60A5FA)),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    if (e.pinned) const Icon(Icons.star_rounded, size: 16, color: Colors.amber),
                                    const Spacer(),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Pin',
                                      icon: Icon(
                                        e.pinned ? Icons.star_rounded : Icons.star_outline_rounded,
                                        size: 19,
                                        color: e.pinned ? Colors.amber : Colors.grey,
                                      ),
                                      onPressed: () => _togglePin(e),
                                    ),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Read Aloud',
                                      icon: const Icon(Icons.volume_up_rounded, size: 19, color: Color(0xFF10B981)),
                                      onPressed: () => _speakToggle(e),
                                    ),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Copy',
                                      icon: const Icon(Icons.copy_rounded, size: 17),
                                      onPressed: () async {
                                        await Clipboard.setData(ClipboardData(text: '${e.title}\n\n${e.content}'));
                                        _toast('📋 Copied!');
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  e.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  e.content,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400, height: 1.35),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    if (e.reminderDate != null || e.reminderNote.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                        margin: const EdgeInsets.only(right: 8),
                                        decoration: BoxDecoration(
                                          color: Colors.amber.withOpacity(0.16),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          e.reminderDate != null
                                              ? '⏰ ${formatDateTimeLabel(e.reminderDate!)}'
                                              : '⏰ ${e.reminderNote}',
                                          style: const TextStyle(fontSize: 10.5, color: Colors.amber),
                                        ),
                                      ),
                                    const Spacer(),
                                    Text(
                                      e.updatedAt,
                                      style: TextStyle(fontSize: 10.5, color: Colors.grey.shade500),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFolderChip(String folder, IconData icon) {
    final selected = _selectedFolder == folder;
    final count = _folderCount(folder);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        selected: selected,
        avatar: Icon(icon, size: 15),
        label: Text('$folder ($count)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        onSelected: (_) => setState(() => _selectedFolder = folder),
      ),
    );
  }
}

// ==================== FULL NOTE READER SCREEN ====================
class NoteReaderPage extends StatefulWidget {
  final DiaryEntry entry;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onTogglePin;

  const NoteReaderPage({
    super.key,
    required this.entry,
    required this.onEdit,
    required this.onDelete,
    required this.onTogglePin,
  });

  @override
  State<NoteReaderPage> createState() => _NoteReaderPageState();
}

class _NoteReaderPageState extends State<NoteReaderPage> {
  final FlutterTts _tts = FlutterTts();
  bool _speaking = false;

  @override
  void dispose() {
    _tts.stop();
    super.dispose();
  }

  Future<void> _speak() async {
    if (_speaking) {
      await _tts.stop();
      setState(() => _speaking = false);
      return;
    }
    setState(() => _speaking = true);
    _tts.setCompletionHandler(() {
      if (mounted) setState(() => _speaking = false);
    });
    await _tts.setLanguage(widget.entry.lang);
    await _tts.setSpeechRate(0.48);
    await _tts.speak('${widget.entry.title}. ${widget.entry.content}');
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final dt = e.reminderDate ?? DateTime.now().add(const Duration(hours: 1));
    return Scaffold(
      appBar: AppBar(
        title: Text('📁 ${e.folder}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        actions: [
          IconButton(icon: Icon(e.pinned ? Icons.star_rounded : Icons.star_outline_rounded, color: e.pinned ? Colors.amber : null), onPressed: widget.onTogglePin),
          IconButton(icon: Icon(_speaking ? Icons.stop_circle : Icons.volume_up_rounded, color: _speaking ? Colors.redAccent : const Color(0xFF10B981)), onPressed: _speak),
          IconButton(
            icon: const Icon(Icons.copy_rounded),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: '${e.title}\n\n${e.content}'));
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('📋 Copied!')));
              }
            },
          ),
          IconButton(icon: const Icon(Icons.delete_outline, color: Colors.redAccent), onPressed: widget.onDelete),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFF2563EB),
        foregroundColor: Colors.white,
        onPressed: widget.onEdit,
        icon: const Icon(Icons.edit_note),
        label: const Text('Update / Speak More'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
        children: [
          Text(e.title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          Text('Saved: ${e.createdAt} • Updated: ${e.updatedAt}', style: TextStyle(fontSize: 11.5, color: Colors.grey.shade500)),
          if (e.reminderDate != null || e.reminderNote.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.amber.withOpacity(0.14),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.amber.withOpacity(0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.reminderDate != null ? '⏰ Reminder: ${formatDateTimeLabel(e.reminderDate!)}' : '⏰ Reminder: ${e.reminderNote}',
                    style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.amber),
                  ),
                  if (e.reminderNote.isNotEmpty && e.reminderDate != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(e.reminderNote, style: const TextStyle(fontSize: 12.5)),
                    ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => triggerNativeAlarm(context, dt, e.title),
                          icon: const Icon(Icons.alarm_add_rounded, size: 18),
                          label: const Text('Set Alarm'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => triggerNativeCalendarEvent(context, dt, e.title, e.content),
                          icon: const Icon(Icons.calendar_month_rounded, size: 18),
                          label: const Text('Add Calendar'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          SelectableText(e.content, style: const TextStyle(fontSize: 15.5, height: 1.55)),
        ],
      ),
    );
  }
}

// ==================== VOICE NOTE EDITOR SCREEN (Folders + Real Alarm + Calendar) ====================
class NoteEditorPage extends StatefulWidget {
  final List<String> folders;
  final String initialFolder;
  final DiaryEntry? existing;

  const NoteEditorPage({
    super.key,
    required this.folders,
    required this.initialFolder,
    this.existing,
  });

  @override
  State<NoteEditorPage> createState() => _NoteEditorPageState();
}

class _NoteEditorPageState extends State<NoteEditorPage> {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _contentCtrl = TextEditingController();
  final TextEditingController _reminderCtrl = TextEditingController();

  late String _folder;
  late String _lang;
  DateTime? _reminderDateTime;
  bool _pinned = false;
  bool _isListening = false;
  bool _speechReady = false;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    _folder = ex?.folder ?? widget.initialFolder;
    _lang = ex?.lang ?? 'ta-IN';
    _titleCtrl.text = ex?.title ?? '';
    _contentCtrl.text = ex?.content ?? '';
    _reminderCtrl.text = ex?.reminderNote ?? '';
    _reminderDateTime = ex?.reminderDate;
    _pinned = ex?.pinned ?? false;
    _initSpeech();
  }

  Future<void> _initSpeech() async {
    _speechReady = await _speech.initialize(
      onStatus: (s) {
        if (s == 'done' || s == 'notListening') {
          if (mounted) setState(() => _isListening = false);
        }
      },
      onError: (_) {
        if (mounted) setState(() => _isListening = false);
      },
    );
  }

  Future<void> _toggleMic() async {
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      return;
    }
    if (!_speechReady) _speechReady = await _speech.initialize();
    if (!_speechReady) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Mic permission தேவை — Settings-ல் Allow பண்ணுங்க')),
        );
      }
      return;
    }
    final baseText = _contentCtrl.text.trim();
    setState(() => _isListening = true);
    await _speech.listen(
      localeId: _lang,
      listenMode: stt.ListenMode.dictation,
      onResult: (res) {
        final spoken = res.recognizedWords;
        setState(() {
          _contentCtrl.text = baseText.isEmpty ? spoken : '$baseText $spoken';
          _contentCtrl.selection = TextSelection.fromPosition(
            TextPosition(offset: _contentCtrl.text.length),
          );
        });
      },
    );
  }

  Future<void> _pickReminderDateTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _reminderDateTime ?? now,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: DateTime(now.year + 5),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_reminderDateTime ?? now.add(const Duration(hours: 1))),
    );
    if (time == null) return;
    setState(() {
      _reminderDateTime = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  void _save() {
    final content = _contentCtrl.text.trim();
    if (content.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('முதலில் பேசி அல்லது டைப் பண்ணி குறிப்பு எழுதுங்க!')),
      );
      return;
    }
    final title = _titleCtrl.text.trim().isEmpty
        ? (content.length > 34 ? '${content.substring(0, 34)}...' : content)
        : _titleCtrl.text.trim();
    final nowStr = formatDateTimeLabel(DateTime.now());
    final entry = DiaryEntry(
      id: widget.existing?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
      title: title,
      content: content,
      folder: _folder,
      lang: _lang,
      reminderNote: _reminderCtrl.text.trim(),
      reminderIso: _reminderDateTime?.toIso8601String(),
      pinned: _pinned,
      createdAt: widget.existing?.createdAt ?? nowStr,
      updatedAt: nowStr,
    );
    Navigator.pop(context, entry);
  }

  @override
  Widget build(BuildContext context) {
    final words = _contentCtrl.text.trim().isEmpty ? 0 : _contentCtrl.text.trim().split(RegExp(r'\s+')).length;
    final isEdit = widget.existing != null;
    final dt = _reminderDateTime ?? DateTime.now().add(const Duration(hours: 1));

    return Scaffold(
      appBar: AppBar(
        title: Text(isEdit ? '✏️ Update Note' : '✨ New Voice Note'),
        actions: [
          IconButton(
            tooltip: 'Pin Note',
            icon: Icon(_pinned ? Icons.star_rounded : Icons.star_outline_rounded, color: _pinned ? Colors.amber : null),
            onPressed: () => setState(() => _pinned = !_pinned),
          ),
          TextButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.check),
            label: Text(isEdit ? 'Update' : 'Save', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          // Folder + Language Row
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: widget.folders.contains(_folder) ? _folder : widget.folders.first,
                  decoration: const InputDecoration(
                    labelText: '📁 Save to Folder',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: widget.folders
                      .map((f) => DropdownMenuItem(value: f, child: Text(f, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _folder = v);
                  },
                ),
              ),
              const SizedBox(width: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'ta-IN', label: Text('தமிழ்')),
                  ButtonSegment(value: 'en-IN', label: Text('EN')),
                ],
                selected: {_lang},
                onSelectionChanged: (v) => setState(() => _lang = v.first),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(
              labelText: 'தலைப்பு (Title)',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _contentCtrl,
            maxLines: 9,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'இங்கே பேசி அல்லது டைப் பண்ணுங்க...',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4, right: 4),
            child: Align(
              alignment: Alignment.centerRight,
              child: Text('$words words • ${_contentCtrl.text.length} chars', style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
            ),
          ),
          const SizedBox(height: 8),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: _isListening ? Colors.red : const Color(0xFF059669),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            onPressed: _toggleMic,
            icon: Icon(_isListening ? Icons.stop_circle : Icons.mic),
            label: Text(_isListening ? 'Listening... Tap to Stop' : 'Speak Now (தமிழ் / EN)'),
          ),
          const SizedBox(height: 16),

          // Real Alarm + Calendar Reminder Section
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('⏰ Real Alarm & 📅 Calendar Reminder', style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _reminderCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Reminder note (எ.கா. Morning 7 AM Check)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _pickReminderDateTime,
                    icon: const Icon(Icons.event_available_rounded),
                    label: Text(
                      _reminderDateTime != null
                          ? 'Selected: ${formatDateTimeLabel(_reminderDateTime!)}'
                          : 'Pick Date & Time',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.amber.shade700, foregroundColor: Colors.white),
                          onPressed: () => triggerNativeAlarm(context, dt, _titleCtrl.text.trim()),
                          icon: const Icon(Icons.alarm_add_rounded, size: 18),
                          label: const Text('Set Phone Alarm'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                          onPressed: () => triggerNativeCalendarEvent(context, dt, _titleCtrl.text.trim(), _contentCtrl.text.trim()),
                          icon: const Icon(Icons.calendar_month_rounded, size: 18),
                          label: const Text('Add to Calendar'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
