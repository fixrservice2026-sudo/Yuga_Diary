import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'pdf_helper.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const YugasDiaryApp());
}

const MethodChannel kSystemChannel =
    MethodChannel('com.fixrservice.yugas_diary/system');

const List<String> kDefaultFolders = [
  'Personal',
  'Accounts & Logins',
  'Work & Business',
  'Ideas',
  'Daily',
];

const List<String> kVaultCategories = [
  'Certificate',
  'ID Proof',
  'Bill / Invoice',
  'Personal Photo',
  'Important File',
  'Other',
];

// ==================== MODELS ====================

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
      (reminderIso != null && reminderIso!.isNotEmpty)
          ? DateTime.tryParse(reminderIso!)
          : null;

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
        id: j['id']?.toString() ??
            DateTime.now().millisecondsSinceEpoch.toString(),
        title: j['title']?.toString() ?? '',
        content: j['content']?.toString() ?? '',
        folder: (j['folder']?.toString().isNotEmpty == true)
            ? j['folder'].toString()
            : 'Personal',
        lang: (j['lang']?.toString().isNotEmpty == true)
            ? j['lang'].toString()
            : 'ta-IN',
        reminderNote: j['reminderNote']?.toString() ?? '',
        reminderIso: (j['reminderIso']?.toString().isNotEmpty == true)
            ? j['reminderIso'].toString()
            : null,
        pinned: j['pinned'] == true,
        createdAt: j['createdAt']?.toString() ?? '',
        updatedAt: j['updatedAt']?.toString() ?? '',
      );
}

class VaultItem {
  final String id;
  String title;
  String category;
  String fileName; // Stored inside <appDocs>/yugas_vault/<fileName>
  String originalName;
  String ext;
  int sizeBytes;
  String addedAt;

  VaultItem({
    required this.id,
    required this.title,
    required this.category,
    required this.fileName,
    required this.originalName,
    required this.ext,
    required this.sizeBytes,
    required this.addedAt,
  });

  bool get isImage => const [
        'jpg',
        'jpeg',
        'png',
        'webp',
        'gif',
        'bmp',
      ].contains(ext.toLowerCase());

  bool get isPdf => ext.toLowerCase() == 'pdf';

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'category': category,
        'fileName': fileName,
        'originalName': originalName,
        'ext': ext,
        'sizeBytes': sizeBytes,
        'addedAt': addedAt,
      };

  factory VaultItem.fromJson(Map<String, dynamic> j) => VaultItem(
        id: j['id']?.toString() ??
            DateTime.now().millisecondsSinceEpoch.toString(),
        title: j['title']?.toString() ?? 'Untitled',
        category: (j['category']?.toString().isNotEmpty == true)
            ? j['category'].toString()
            : 'Important File',
        fileName: j['fileName']?.toString() ?? '',
        originalName: j['originalName']?.toString() ?? '',
        ext: j['ext']?.toString() ?? '',
        sizeBytes: (j['sizeBytes'] is num) ? (j['sizeBytes'] as num).toInt() : 0,
        addedAt: j['addedAt']?.toString() ?? '',
      );
}

// ==================== HELPERS ====================

String formatDateTimeLabel(DateTime n) {
  final hh = n.hour > 12 ? n.hour - 12 : (n.hour == 0 ? 12 : n.hour);
  final am = n.hour >= 12 ? 'PM' : 'AM';
  final mm = n.minute.toString().padLeft(2, '0');
  return '${n.day.toString().padLeft(2, '0')}/${n.month.toString().padLeft(2, '0')}/${n.year} • $hh:$mm $am';
}

String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String formatBackupAge(String? iso) {
  if (iso == null || iso.isEmpty) return 'இன்னும் Backup எடுக்கவில்லை';
  final dt = DateTime.tryParse(iso);
  if (dt == null) return 'இன்னும் Backup எடுக்கவில்லை';
  final diff = DateTime.now().difference(dt);
  if (diff.inMinutes < 2) return 'Just now';
  if (diff.inHours < 1) return '${diff.inMinutes} mins ago';
  if (diff.inDays < 1) return '${diff.inHours} hrs ago';
  return '${diff.inDays} day${diff.inDays == 1 ? '' : 's'} ago';
}

bool isBackupOverdue(String? iso) {
  if (iso == null || iso.isEmpty) return false;
  final dt = DateTime.tryParse(iso);
  if (dt == null) return false;
  return DateTime.now().difference(dt).inDays >= 7;
}

Future<Directory> getVaultDir() async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory('${docs.path}/yugas_vault');
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<Directory> getAutoBackupDir() async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory('${docs.path}/yugas_auto_backup');
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<bool> triggerNativeAlarm(
  BuildContext context,
  DateTime dt,
  String label,
) async {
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

Future<void> shareFileNative(
  String path, {
  String? subject,
  String? text,
}) async {
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile(path)],
      subject: subject,
      text: text,
    ),
  );
}

// ==================== APP ====================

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

// ==================== HOME (DIARY + VAULT TABS) ====================

class DiaryHomePage extends StatefulWidget {
  final bool isDark;
  final VoidCallback onToggleTheme;

  const DiaryHomePage({
    super.key,
    required this.isDark,
    required this.onToggleTheme,
  });

  @override
  State<DiaryHomePage> createState() => _DiaryHomePageState();
}

class _DiaryHomePageState extends State<DiaryHomePage> {
  // Existing v1/v2 keys preserved verbatim — ZERO data loss!
  static const String _entriesKey = 'yugas_diary_entries_v1';
  static const String _foldersKey = 'yugas_diary_folders_v1';
  static const String _pinKey = 'yugas_diary_pin_v1';

  // New v3 keys
  static const String _vaultKey = 'yugas_vault_items_v1';
  static const String _lastNotesBackupKey = 'yugas_last_notes_backup_iso';
  static const String _lastVaultBackupKey = 'yugas_last_vault_backup_iso';

  final FlutterTts _tts = FlutterTts();
  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _vaultSearchCtrl = TextEditingController();

  int _tabIndex = 0;

  // Diary state
  List<DiaryEntry> _entries = [];
  List<String> _folders = List.from(kDefaultFolders);
  String _selectedFolder = 'All';
  String _searchQuery = '';
  bool _speaking = false;

  // Vault state
  List<VaultItem> _vaultItems = [];
  String _selectedVaultCat = 'All';
  String _vaultSearchQuery = '';
  bool _vaultUnlocked = true;
  String _vaultDirPath = '';

  // Shared PIN & Backup state
  String _savedPin = '';
  bool _appUnlocked = true;
  String? _lastNotesBackupIso;
  String? _lastVaultBackupIso;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tts.setCompletionHandler(() {
      if (mounted) setState(() => _speaking = false);
    });
    _loadAllData();
  }

  Future<void> _loadAllData() async {
    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getString(_pinKey) ?? '';
    final savedFolders = prefs.getStringList(_foldersKey);
    final rawEntries = prefs.getString(_entriesKey);
    final rawVault = prefs.getString(_vaultKey);
    final vaultDir = await getVaultDir();

    List<DiaryEntry> loadedEntries = [];
    if (rawEntries != null && rawEntries.isNotEmpty) {
      try {
        final list = jsonDecode(rawEntries) as List<dynamic>;
        loadedEntries = list
            .map((e) => DiaryEntry.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {}
    }

    List<VaultItem> loadedVault = [];
    if (rawVault != null && rawVault.isNotEmpty) {
      try {
        final list = jsonDecode(rawVault) as List<dynamic>;
        loadedVault = list
            .map((e) => VaultItem.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {}
    }

    setState(() {
      _folders = (savedFolders != null && savedFolders.isNotEmpty)
          ? savedFolders
          : List.from(kDefaultFolders);
      _entries = loadedEntries;
      _vaultItems = loadedVault;
      _vaultDirPath = vaultDir.path;
      _savedPin = pin;
      _appUnlocked = pin.isEmpty;
      _vaultUnlocked = pin.isEmpty;
      _lastNotesBackupIso = prefs.getString(_lastNotesBackupKey);
      _lastVaultBackupIso = prefs.getString(_lastVaultBackupKey);
    });
  }

  Future<void> _persistEntries() async {
    final prefs = await SharedPreferences.getInstance();
    final payload = jsonEncode(_entries.map((e) => e.toJson()).toList());
    await prefs.setString(_entriesKey, payload);
    // Silent Local Auto-Backup inside app storage
    await _writeLocalAutoBackup();
  }

  Future<void> _persistFolders() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_foldersKey, _folders);
    await _writeLocalAutoBackup();
  }

  Future<void> _persistVault() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _vaultKey,
      jsonEncode(_vaultItems.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _writeLocalAutoBackup() async {
    try {
      final dir = await getAutoBackupDir();
      final file = File('${dir.path}/notes_latest.json');
      final payload = jsonEncode({
        'app': "Yuga's Diary",
        'type': 'notes_backup',
        'version': 3,
        'savedAt': DateTime.now().toIso8601String(),
        'folders': _folders,
        'entries': _entries.map((e) => e.toJson()).toList(),
      });
      await file.writeAsString(payload);
    } catch (_) {}
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  // ==================== DIARY ACTIONS ====================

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
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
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
          initialFolder: existing?.folder ??
              (_selectedFolder == 'All' ? _folders.first : _selectedFolder),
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

  Future<void> _exportNotePdf(DiaryEntry e) async {
    setState(() => _busy = true);
    try {
      final remText = e.reminderDate != null
          ? formatDateTimeLabel(e.reminderDate!)
          : e.reminderNote;
      final pdfFile = await buildNotePdfFile(
        title: e.title,
        folder: e.folder,
        createdAt: e.createdAt,
        updatedAt: e.updatedAt,
        reminderText: remText,
        content: e.content,
      );
      await shareFileNative(
        pdfFile.path,
        subject: "${e.title} - Yuga's Diary PDF",
      );
    } catch (err) {
      _toast('❌ PDF error: $err');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ==================== VAULT ACTIONS ====================

  Future<void> _showAddVaultSheet() async {
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Add to Document Vault',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              const Text(
                'Certificates, ID proofs, bills, photos & PDFs போன்ல offline-ஆ சேவ் ஆகும்.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 14),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  child: Icon(Icons.camera_alt_rounded),
                ),
                title: const Text('Take Photo (Camera)'),
                subtitle: const Text('Certificate / Bill / ID நேரா போட்டோ எடுக்க'),
                onTap: () {
                  Navigator.pop(ctx);
                  _addVaultFromImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFF059669),
                  foregroundColor: Colors.white,
                  child: Icon(Icons.photo_library_rounded),
                ),
                title: const Text('Pick Photo (Gallery)'),
                subtitle: const Text('பழைய போட்டோக்கள் & screenshots சேர்க்க'),
                onTap: () {
                  Navigator.pop(ctx);
                  _addVaultFromImage(ImageSource.gallery);
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFD97706),
                  foregroundColor: Colors.white,
                  child: Icon(Icons.upload_file_rounded),
                ),
                title: const Text('Pick File / PDF / Document'),
                subtitle: const Text('PDF, DOC, TXT, ZIP, Image எதுவேணும்'),
                onTap: () {
                  Navigator.pop(ctx);
                  _addVaultFromFilePicker();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<Map<String, String>?> _promptVaultMetadata(String defaultTitle,
      {String defaultCategory = 'Certificate'}) async {
    final titleCtrl = TextEditingController(text: defaultTitle);
    String cat = kVaultCategories.contains(defaultCategory)
        ? defaultCategory
        : 'Important File';
    return showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Save Document Details'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Document Name',
                  hintText: 'எ.கா. Aadhaar Card, 10th Marksheet',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: cat,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  border: OutlineInputBorder(),
                ),
                items: kVaultCategories
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setDlgState(() => cat = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final t = titleCtrl.text.trim();
                Navigator.pop(ctx, {
                  'title': t.isEmpty ? defaultTitle : t,
                  'category': cat,
                });
              },
              child: const Text('Save to Vault'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addVaultFromImage(ImageSource source) async {
    try {
      final XFile? picked = await _imagePicker.pickImage(
        source: source,
        imageQuality: 92,
      );
      if (picked == null) return;
      final rawName = picked.name;
      final ext = rawName.contains('.')
          ? rawName.split('.').last.toLowerCase()
          : 'jpg';
      final defaultTitle = rawName.contains('.')
          ? rawName.substring(0, rawName.lastIndexOf('.'))
          : 'Photo_${DateTime.now().millisecondsSinceEpoch}';

      final meta = await _promptVaultMetadata(
        defaultTitle,
        defaultCategory:
            source == ImageSource.camera ? 'Certificate' : 'Personal Photo',
      );
      if (meta == null) return;

      final bytes = await picked.readAsBytes();
      await _saveBytesToVault(
        bytes: bytes,
        originalName: rawName,
        ext: ext,
        title: meta['title']!,
        category: meta['category']!,
      );
    } catch (e) {
      _toast('❌ Photo add error: $e');
    }
  }

  Future<void> _addVaultFromFilePicker() async {
    try {
      final PlatformFile? file = await FilePicker.pickFile();
      if (file == null) return;
      final rawName = file.name;
      final ext = rawName.contains('.')
          ? rawName.split('.').last.toLowerCase()
          : 'bin';
      final defaultTitle = rawName.contains('.')
          ? rawName.substring(0, rawName.lastIndexOf('.'))
          : rawName;

      final meta = await _promptVaultMetadata(
        defaultTitle,
        defaultCategory: ext == 'pdf' ? 'Certificate' : 'Important File',
      );
      if (meta == null) return;

      final bytes = await file.readAsBytes();
      await _saveBytesToVault(
        bytes: bytes,
        originalName: rawName,
        ext: ext,
        title: meta['title']!,
        category: meta['category']!,
      );
    } catch (e) {
      _toast('❌ File pick error: $e');
    }
  }

  Future<void> _saveBytesToVault({
    required Uint8List bytes,
    required String originalName,
    required String ext,
    required String title,
    required String category,
  }) async {
    setState(() => _busy = true);
    try {
      final dir = await getVaultDir();
      final id = DateTime.now().millisecondsSinceEpoch.toString();
      final cleanExt = ext.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
      final safeExt = cleanExt.isEmpty ? 'bin' : cleanExt;
      final storedName = 'doc_$id.$safeExt';
      final destFile = File('${dir.path}/$storedName');
      await destFile.writeAsBytes(bytes);

      final item = VaultItem(
        id: id,
        title: title,
        category: category,
        fileName: storedName,
        originalName: originalName,
        ext: safeExt,
        sizeBytes: bytes.length,
        addedAt: formatDateTimeLabel(DateTime.now()),
      );

      setState(() {
        _vaultDirPath = dir.path;
        _vaultItems.insert(0, item);
      });
      await _persistVault();
      _toast('✅ "$title" Vault-ல் சேவ் ஆகிவிட்டது!');
    } catch (e) {
      _toast('❌ Vault save error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteVaultItem(VaultItem item) async {
    try {
      final f = File('$_vaultDirPath/${item.fileName}');
      if (await f.exists()) await f.delete();
    } catch (_) {}
    setState(() => _vaultItems.removeWhere((x) => x.id == item.id));
    await _persistVault();
    _toast('🗑️ "${item.title}" நீக்கப்பட்டது');
  }

  Future<void> _openVaultItem(VaultItem item) async {
    final file = File('$_vaultDirPath/${item.fileName}');
    if (!await file.exists()) {
      _toast('⚠️ ஃபைல் கிடைக்கவில்லை!');
      return;
    }
    if (item.isImage) {
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => VaultImagePreviewPage(
            item: item,
            file: file,
            onDelete: () async {
              Navigator.pop(context);
              await _deleteVaultItem(item);
            },
          ),
        ),
      );
    } else {
      await shareFileNative(
        file.path,
        subject: item.title,
        text: "${item.title} (${item.category})",
      );
    }
  }

  Future<void> _exportVaultImageToPdf(VaultItem item) async {
    final file = File('$_vaultDirPath/${item.fileName}');
    if (!await file.exists()) {
      _toast('⚠️ Photo கிடைக்கவில்லை!');
      return;
    }
    setState(() => _busy = true);
    try {
      final pdfFile = await buildImagePdfFile(
        imageFile: file,
        title: item.title,
        category: item.category,
      );
      await shareFileNative(
        pdfFile.path,
        subject: '${item.title}.pdf',
      );
    } catch (e) {
      _toast('❌ PDF error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ==================== OPTION B: BACKUP & RESTORE (ZERO API) ====================

  Future<void> _backupNotesToDrive() async {
    setState(() => _busy = true);
    try {
      final tempDir = await getTemporaryDirectory();
      final dateTag = DateTime.now().toIso8601String().substring(0, 10);
      final file = File('${tempDir.path}/YugasDiary_Notes_$dateTag.json');
      final payload = jsonEncode({
        'app': "Yuga's Diary",
        'type': 'notes_backup',
        'version': 3,
        'savedAt': DateTime.now().toIso8601String(),
        'folders': _folders,
        'entries': _entries.map((e) => e.toJson()).toList(),
      });
      await file.writeAsString(payload);

      await shareFileNative(
        file.path,
        subject: "Yuga's Diary Notes Backup ($dateTag)",
        text: "Save this .json file to Google Drive for backup.",
      );

      final nowIso = DateTime.now().toIso8601String();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastNotesBackupKey, nowIso);
      setState(() => _lastNotesBackupIso = nowIso);
      _toast('☁️ Share Menu-ல "Save to Drive" தேர்ந்தெடுங்க!');
    } catch (e) {
      _toast('❌ Notes Backup error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreNotesFromFile() async {
    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes);
      await _applyNotesBackupJson(text);
    } catch (e) {
      _toast('❌ Restore error: $e');
    }
  }

  Future<void> _applyNotesBackupJson(String jsonText) async {
    try {
      final data = jsonDecode(jsonText.trim()) as Map<String, dynamic>;
      final fList = (data['folders'] as List<dynamic>? ?? [])
          .map((x) => x.toString())
          .toList();
      final eList = (data['entries'] as List<dynamic>? ?? [])
          .map((x) => DiaryEntry.fromJson(x as Map<String, dynamic>))
          .toList();

      setState(() {
        if (fList.isNotEmpty) {
          for (final f in fList) {
            if (!_folders.contains(f)) _folders.add(f);
          }
        }
        // Merge without losing newer local notes
        final existingIds = _entries.map((e) => e.id).toSet();
        int added = 0;
        for (final entry in eList) {
          if (!existingIds.contains(entry.id)) {
            _entries.add(entry);
            added++;
          }
        }
        if (added == 0 && _entries.isEmpty) _entries = eList;
        _sortEntries();
      });
      await _persistFolders();
      await _persistEntries();
      _toast('✅ ${eList.length} Notes Backup Restored!');
    } catch (_) {
      _toast('❌ தவறான JSON Backup file!');
    }
  }

  Future<void> _backupVaultToDrive() async {
    if (_vaultItems.isEmpty) {
      _toast('Vault-ல இன்னும் எந்த file-ம் இல்லை!');
      return;
    }
    setState(() => _busy = true);
    try {
      final archive = Archive();
      final manifest = jsonEncode({
        'app': "Yuga's Diary",
        'type': 'vault_backup',
        'version': 3,
        'savedAt': DateTime.now().toIso8601String(),
        'items': _vaultItems.map((e) => e.toJson()).toList(),
      });
      final manifestBytes = utf8.encode(manifest);
      archive.addFile(
        ArchiveFile('vault_manifest.json', manifestBytes.length, manifestBytes),
      );

      final dir = await getVaultDir();
      for (final item in _vaultItems) {
        final f = File('${dir.path}/${item.fileName}');
        if (await f.exists()) {
          final bytes = await f.readAsBytes();
          archive.addFile(
            ArchiveFile('files/${item.fileName}', bytes.length, bytes),
          );
        }
      }

      final zipBytes = ZipEncoder().encode(archive);
      final tempDir = await getTemporaryDirectory();
      final dateTag = DateTime.now().toIso8601String().substring(0, 10);
      final zipFile = File('${tempDir.path}/YugasDiary_Vault_$dateTag.zip');
      await zipFile.writeAsBytes(zipBytes);

      await shareFileNative(
        zipFile.path,
        subject: "Yuga's Diary Vault Backup ($dateTag)",
        text: "Save this .zip file to Google Drive for backup.",
      );

      final nowIso = DateTime.now().toIso8601String();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastVaultBackupKey, nowIso);
      setState(() => _lastVaultBackupIso = nowIso);
      _toast('☁️ Share Menu-ல "Save to Drive" தேர்ந்தெடுங்க!');
    } catch (e) {
      _toast('❌ Vault Backup error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreVaultFromZip() async {
    setState(() => _busy = true);
    try {
      final PlatformFile? picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      if (picked == null) return;
      final zipBytes = await picked.readAsBytes();
      final archive = ZipDecoder().decodeBytes(zipBytes);

      ArchiveFile? manifestFile;
      for (final f in archive) {
        if (f.name == 'vault_manifest.json') {
          manifestFile = f;
          break;
        }
      }
      if (manifestFile == null) {
        _toast('❌ இது Yuga\'s Diary Vault ZIP இல்லை!');
        return;
      }

      final manifestStr = utf8.decode(manifestFile.content as List<int>);
      final data = jsonDecode(manifestStr) as Map<String, dynamic>;
      final restoredItems = (data['items'] as List<dynamic>? ?? [])
          .map((e) => VaultItem.fromJson(e as Map<String, dynamic>))
          .toList();

      final dir = await getVaultDir();
      for (final f in archive) {
        if (f.isFile && f.name.startsWith('files/')) {
          final fileName = f.name.substring('files/'.length);
          if (fileName.isNotEmpty) {
            final outFile = File('${dir.path}/$fileName');
            await outFile.writeAsBytes(f.content as List<int>);
          }
        }
      }

      setState(() {
        _vaultDirPath = dir.path;
        final existingIds = _vaultItems.map((x) => x.id).toSet();
        for (final item in restoredItems) {
          if (!existingIds.contains(item.id)) {
            _vaultItems.add(item);
          }
        }
      });
      await _persistVault();
      _toast('✅ ${restoredItems.length} Vault Files Restored!');
    } catch (e) {
      _toast('❌ Vault Restore error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showBackupDialog() async {
    final pasteCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('☁️ Drive Backup & Restore'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Notes section
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '📝 Notes Backup (.json)',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      'Last Drive Backup: ${formatBackupAge(_lastNotesBackupIso)}',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _backupNotesToDrive();
                      },
                      icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                      label: const Text('Save Notes to Drive (.json)'),
                    ),
                    const SizedBox(height: 6),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _restoreNotesFromFile();
                      },
                      icon: const Icon(Icons.restore_rounded, size: 18),
                      label: const Text('Restore Notes (.json file)'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Vault section
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF059669).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '🔐 Vault Backup (.zip) • ${_vaultItems.length} files',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      'Last Drive Backup: ${formatBackupAge(_lastVaultBackupIso)}',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF059669),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _backupVaultToDrive();
                      },
                      icon: const Icon(Icons.archive_rounded, size: 18),
                      label: const Text('Save Vault to Drive (.zip)'),
                    ),
                    const SizedBox(height: 6),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _restoreVaultFromZip();
                      },
                      icon: const Icon(Icons.unarchive_rounded, size: 18),
                      label: const Text('Restore Vault (.zip file)'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '✅ Local Auto-Backup ON: ஒவ்வொரு note சேவ் ஆகும்போதும் போன்ல latest backup தானா சேவ் ஆகும். Share Menu → "Save to Drive" தட்டினா Drive-ல சேவ் ஆகும்.',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pasteCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  hintText: 'Or paste old Notes JSON here...',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () async {
              final raw = pasteCtrl.text.trim();
              if (raw.isEmpty) return;
              Navigator.pop(ctx);
              await _applyNotesBackupJson(raw);
            },
            child: const Text('Restore Text'),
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
        title: Text(
          _savedPin.isEmpty ? '🔒 Set 4-Digit PIN' : '🔓 Change / Remove PIN',
        ),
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
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final p = pinCtrl.text.trim();
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString(_pinKey, p);
              setState(() {
                _savedPin = p;
                if (p.isEmpty) {
                  _appUnlocked = true;
                  _vaultUnlocked = true;
                }
              });
              if (ctx.mounted) Navigator.pop(ctx);
              _toast(
                p.isEmpty
                    ? '🔓 PIN Lock நீக்கப்பட்டது'
                    : '🔒 PIN Lock Set ஆகிவிட்டது',
              );
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  int _folderCount(String folder) => folder == 'All'
      ? _entries.length
      : _entries.where((e) => e.folder == folder).length;

  int _vaultCatCount(String cat) => cat == 'All'
      ? _vaultItems.length
      : _vaultItems.where((x) => x.category == cat).length;

  // ==================== BUILD ====================

  @override
  Widget build(BuildContext context) {
    if (!_appUnlocked) {
      return _buildPinLockScreen(
        title: "Yuga's Diary Locked",
        onUnlocked: () => setState(() {
          _appUnlocked = true;
          _vaultUnlocked = true;
        }),
      );
    }

    final showBackupBanner =
        isBackupOverdue(_lastNotesBackupIso) || isBackupOverdue(_lastVaultBackupIso);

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
            Text(
              _tabIndex == 0 ? "Yuga's Diary" : 'Document Vault',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        actions: [
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
            ),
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
          IconButton(
            tooltip: 'PIN Lock',
            icon: const Icon(Icons.lock_outline),
            onPressed: _showPinDialog,
          ),
          IconButton(
            tooltip: 'Drive Backup & Restore',
            icon: const Icon(Icons.cloud_done_outlined),
            onPressed: _showBackupDialog,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) {
          setState(() {
            if (_tabIndex == 1 && idx == 0 && _savedPin.isNotEmpty) {
              // Lock vault again when leaving tab
              _vaultUnlocked = false;
            }
            _tabIndex = idx;
          });
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.book_outlined),
            selectedIcon: Icon(Icons.book_rounded),
            label: 'Diary Notes',
          ),
          NavigationDestination(
            icon: Icon(Icons.folder_special_outlined),
            selectedIcon: Icon(Icons.folder_special_rounded),
            label: 'Document Vault',
          ),
        ],
      ),
      floatingActionButton: _tabIndex == 0
          ? FloatingActionButton.extended(
              backgroundColor: const Color(0xFF2563EB),
              foregroundColor: Colors.white,
              onPressed: () => _openEditor(),
              icon: const Icon(Icons.mic),
              label: const Text(
                'New Voice Note',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            )
          : (_vaultUnlocked
              ? FloatingActionButton.extended(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  onPressed: _showAddVaultSheet,
                  icon: const Icon(Icons.add_photo_alternate_rounded),
                  label: const Text(
                    'Add Doc / Photo',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                )
              : null),
      body: Column(
        children: [
          if (showBackupBanner)
            MaterialBanner(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              content: Text(
                'Last Drive Backup: ${formatBackupAge(_lastNotesBackupIso)} • Save to Drive now!',
                style: const TextStyle(fontSize: 12),
              ),
              leading: const Icon(Icons.cloud_upload_rounded, color: Colors.amber),
              actions: [
                TextButton(
                  onPressed: _showBackupDialog,
                  child: const Text('Backup'),
                ),
              ],
            ),
          Expanded(
            child: _tabIndex == 0 ? _buildDiaryTab() : _buildVaultTab(),
          ),
        ],
      ),
    );
  }

  Widget _buildPinLockScreen({
    required String title,
    required VoidCallback onUnlocked,
    bool embedded = false,
  }) {
    final unlockCtrl = TextEditingController();
    final content = Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image.asset('assets/icon.png', width: 78, height: 78),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: unlockCtrl,
              keyboardType: TextInputType.number,
              maxLength: 4,
              obscureText: true,
              textAlign: TextAlign.center,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'Enter 4-Digit PIN',
              ),
            ),
            const SizedBox(height: 10),
            ElevatedButton(
              onPressed: () {
                if (unlockCtrl.text.trim() == _savedPin) {
                  onUnlocked();
                } else {
                  _toast('❌ Wrong PIN!');
                }
              },
              child: const Text('Unlock'),
            ),
          ],
        ),
      ),
    );
    return embedded ? content : Scaffold(body: content);
  }

  Widget _buildDiaryTab() {
    final filtered = _entries.where((e) {
      final matchFolder =
          _selectedFolder == 'All' || e.folder == _selectedFolder;
      if (!matchFolder) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return e.title.toLowerCase().contains(q) ||
          e.content.toLowerCase().contains(q) ||
          e.folder.toLowerCase().contains(q) ||
          e.reminderNote.toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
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
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              isDense: true,
            ),
          ),
        ),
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
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.folder_open_rounded,
                          size: 52,
                          color: Colors.grey.shade500,
                        ),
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
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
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
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF2563EB)
                                          .withOpacity(0.16),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '📁 ${e.folder}',
                                      style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF60A5FA),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  if (e.pinned)
                                    const Icon(
                                      Icons.star_rounded,
                                      size: 16,
                                      color: Colors.amber,
                                    ),
                                  const Spacer(),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: 'PDF Export',
                                    icon: const Icon(
                                      Icons.picture_as_pdf_rounded,
                                      size: 18,
                                      color: Colors.redAccent,
                                    ),
                                    onPressed: () => _exportNotePdf(e),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: 'Pin',
                                    icon: Icon(
                                      e.pinned
                                          ? Icons.star_rounded
                                          : Icons.star_outline_rounded,
                                      size: 19,
                                      color:
                                          e.pinned ? Colors.amber : Colors.grey,
                                    ),
                                    onPressed: () => _togglePin(e),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: 'Read Aloud',
                                    icon: const Icon(
                                      Icons.volume_up_rounded,
                                      size: 19,
                                      color: Color(0xFF10B981),
                                    ),
                                    onPressed: () => _speakToggle(e),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: 'Copy',
                                    icon: const Icon(Icons.copy_rounded, size: 17),
                                    onPressed: () async {
                                      await Clipboard.setData(
                                        ClipboardData(
                                          text: '${e.title}\n\n${e.content}',
                                        ),
                                      );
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
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                e.content,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.grey.shade400,
                                  height: 1.35,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  if (e.reminderDate != null ||
                                      e.reminderNote.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      margin: const EdgeInsets.only(right: 8),
                                      decoration: BoxDecoration(
                                        color: Colors.amber.withOpacity(0.16),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        e.reminderDate != null
                                            ? '⏰ ${formatDateTimeLabel(e.reminderDate!)}'
                                            : '⏰ ${e.reminderNote}',
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          color: Colors.amber,
                                        ),
                                      ),
                                    ),
                                  const Spacer(),
                                  Text(
                                    e.updatedAt,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: Colors.grey.shade500,
                                    ),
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
    );
  }

  Widget _buildVaultTab() {
    if (!_vaultUnlocked && _savedPin.isNotEmpty) {
      return _buildPinLockScreen(
        title: 'Document Vault Locked',
        embedded: true,
        onUnlocked: () => setState(() => _vaultUnlocked = true),
      );
    }

    final filtered = _vaultItems.where((x) {
      final matchCat =
          _selectedVaultCat == 'All' || x.category == _selectedVaultCat;
      if (!matchCat) return false;
      if (_vaultSearchQuery.isEmpty) return true;
      final q = _vaultSearchQuery.toLowerCase();
      return x.title.toLowerCase().contains(q) ||
          x.category.toLowerCase().contains(q) ||
          x.originalName.toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: TextField(
            controller: _vaultSearchCtrl,
            onChanged: (v) => setState(() => _vaultSearchQuery = v.trim()),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _vaultSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _vaultSearchCtrl.clear();
                        setState(() => _vaultSearchQuery = '');
                      },
                    )
                  : null,
              hintText: 'Search Certificates, IDs, Bills, Photos...',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              isDense: true,
            ),
          ),
        ),
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              _buildVaultCatChip('All'),
              ...kVaultCategories.map(_buildVaultCatChip),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          size: 54,
                          color: Colors.grey.shade500,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'உங்க முக்கிய Certificates, ID Proofs, Bills,\nPhotos & PDFs இங்கே offline-ஆ பாதுகாப்பா சேவ் ஆகும்.\n\nகீழே "+ Add Doc / Photo" அழுத்துங்க!',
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
                    final item = filtered[i];
                    final f = File('$_vaultDirPath/${item.fileName}');
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        onTap: () => _openVaultItem(item),
                        leading: item.isImage
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.file(
                                  f,
                                  width: 50,
                                  height: 50,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const Icon(
                                    Icons.image_not_supported_outlined,
                                    size: 36,
                                  ),
                                ),
                              )
                            : Container(
                                width: 50,
                                height: 50,
                                decoration: BoxDecoration(
                                  color: item.isPdf
                                      ? Colors.redAccent.withOpacity(0.18)
                                      : const Color(0xFF2563EB).withOpacity(0.18),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  item.isPdf
                                      ? Icons.picture_as_pdf_rounded
                                      : Icons.insert_drive_file_rounded,
                                  color: item.isPdf
                                      ? Colors.redAccent
                                      : const Color(0xFF60A5FA),
                                ),
                              ),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${item.category} • ${item.ext.toUpperCase()} • ${formatFileSize(item.sizeBytes)}\n${item.addedAt}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        isThreeLine: true,
                        trailing: PopupMenuButton<String>(
                          onSelected: (val) async {
                            if (val == 'open') {
                              await _openVaultItem(item);
                            } else if (val == 'pdf') {
                              await _exportVaultImageToPdf(item);
                            } else if (val == 'share') {
                              await shareFileNative(
                                f.path,
                                subject: item.title,
                              );
                            } else if (val == 'delete') {
                              await _deleteVaultItem(item);
                            }
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'open',
                              child: Text('👁️ View / Open'),
                            ),
                            if (item.isImage)
                              const PopupMenuItem(
                                value: 'pdf',
                                child: Text('📄 Save as A4 PDF'),
                              ),
                            const PopupMenuItem(
                              value: 'share',
                              child: Text('📤 Share / Drive'),
                            ),
                            const PopupMenuItem(
                              value: 'delete',
                              child: Text('🗑️ Delete'),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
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
        label: Text(
          '$folder ($count)',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        onSelected: (_) => setState(() => _selectedFolder = folder),
      ),
    );
  }

  Widget _buildVaultCatChip(String cat) {
    final selected = _selectedVaultCat == cat;
    final count = _vaultCatCount(cat);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        selected: selected,
        label: Text(
          '$cat ($count)',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        onSelected: (_) => setState(() => _selectedVaultCat = cat),
      ),
    );
  }
}

// ==================== VAULT FULL-SCREEN IMAGE PREVIEW ====================

class VaultImagePreviewPage extends StatefulWidget {
  final VaultItem item;
  final File file;
  final VoidCallback onDelete;

  const VaultImagePreviewPage({
    super.key,
    required this.item,
    required this.file,
    required this.onDelete,
  });

  @override
  State<VaultImagePreviewPage> createState() => _VaultImagePreviewPageState();
}

class _VaultImagePreviewPageState extends State<VaultImagePreviewPage> {
  bool _exporting = false;

  Future<void> _downloadAsPdf() async {
    setState(() => _exporting = true);
    try {
      final pdfFile = await buildImagePdfFile(
        imageFile: widget.file,
        title: widget.item.title,
        category: widget.item.category,
      );
      await shareFileNative(
        pdfFile.path,
        subject: '${widget.item.title}.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('❌ PDF error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.item.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Save as A4 PDF',
            icon: _exporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.picture_as_pdf_rounded),
            onPressed: _exporting ? null : _downloadAsPdf,
          ),
          IconButton(
            tooltip: 'Share / Save to Drive',
            icon: const Icon(Icons.share_rounded),
            onPressed: () =>
                shareFileNative(widget.file.path, subject: widget.item.title),
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
            onPressed: widget.onDelete,
          ),
        ],
      ),
      body: InteractiveViewer(
        minScale: 0.8,
        maxScale: 4.0,
        child: Center(
          child: Image.file(widget.file, fit: BoxFit.contain),
        ),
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
  bool _exportingPdf = false;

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

  Future<void> _exportPdf() async {
    setState(() => _exportingPdf = true);
    try {
      final e = widget.entry;
      final remText = e.reminderDate != null
          ? formatDateTimeLabel(e.reminderDate!)
          : e.reminderNote;
      final pdfFile = await buildNotePdfFile(
        title: e.title,
        folder: e.folder,
        createdAt: e.createdAt,
        updatedAt: e.updatedAt,
        reminderText: remText,
        content: e.content,
      );
      await shareFileNative(
        pdfFile.path,
        subject: "${e.title} - Yuga's Diary PDF",
      );
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('❌ PDF error: $err')),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final dt = e.reminderDate ?? DateTime.now().add(const Duration(hours: 1));
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '📁 ${e.folder}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Export A4 PDF',
            icon: _exportingPdf
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(
                    Icons.picture_as_pdf_rounded,
                    color: Colors.redAccent,
                  ),
            onPressed: _exportingPdf ? null : _exportPdf,
          ),
          IconButton(
            icon: Icon(
              e.pinned ? Icons.star_rounded : Icons.star_outline_rounded,
              color: e.pinned ? Colors.amber : null,
            ),
            onPressed: widget.onTogglePin,
          ),
          IconButton(
            icon: Icon(
              _speaking ? Icons.stop_circle : Icons.volume_up_rounded,
              color: _speaking ? Colors.redAccent : const Color(0xFF10B981),
            ),
            onPressed: _speak,
          ),
          IconButton(
            icon: const Icon(Icons.copy_rounded),
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: '${e.title}\n\n${e.content}'),
              );
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('📋 Copied!')),
                );
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
            onPressed: widget.onDelete,
          ),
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
          Text(
            e.title,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          Text(
            'Saved: ${e.createdAt} • Updated: ${e.updatedAt}',
            style: TextStyle(fontSize: 11.5, color: Colors.grey.shade500),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _exportingPdf ? null : _exportPdf,
            icon: const Icon(Icons.picture_as_pdf_rounded, color: Colors.redAccent),
            label: Text(
              _exportingPdf
                  ? 'Creating PDF...'
                  : 'Download / Share as A4 PDF',
            ),
          ),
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
                    e.reminderDate != null
                        ? '⏰ Reminder: ${formatDateTimeLabel(e.reminderDate!)}'
                        : '⏰ Reminder: ${e.reminderNote}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.amber,
                    ),
                  ),
                  if (e.reminderNote.isNotEmpty && e.reminderDate != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        e.reminderNote,
                        style: const TextStyle(fontSize: 12.5),
                      ),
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
                          onPressed: () => triggerNativeCalendarEvent(
                            context,
                            dt,
                            e.title,
                            e.content,
                          ),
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
          SelectableText(
            e.content,
            style: const TextStyle(fontSize: 15.5, height: 1.55),
          ),
        ],
      ),
    );
  }
}

// ==================== VOICE NOTE EDITOR SCREEN ====================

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
          const SnackBar(
            content: Text('Mic permission தேவை — Settings-ல் Allow பண்ணுங்க'),
          ),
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
      initialTime: TimeOfDay.fromDateTime(
        _reminderDateTime ?? now.add(const Duration(hours: 1)),
      ),
    );
    if (time == null) return;
    setState(() {
      _reminderDateTime =
          DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  void _save() {
    final content = _contentCtrl.text.trim();
    if (content.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('முதலில் பேசி அல்லது டைப் பண்ணி குறிப்பு எழுதுங்க!'),
        ),
      );
      return;
    }
    final title = _titleCtrl.text.trim().isEmpty
        ? (content.length > 34 ? '${content.substring(0, 34)}...' : content)
        : _titleCtrl.text.trim();
    final nowStr = formatDateTimeLabel(DateTime.now());
    final entry = DiaryEntry(
      id: widget.existing?.id ??
          DateTime.now().millisecondsSinceEpoch.toString(),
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
    final words = _contentCtrl.text.trim().isEmpty
        ? 0
        : _contentCtrl.text.trim().split(RegExp(r'\s+')).length;
    final isEdit = widget.existing != null;
    final dt = _reminderDateTime ?? DateTime.now().add(const Duration(hours: 1));

    return Scaffold(
      appBar: AppBar(
        title: Text(isEdit ? '✏️ Update Note' : '✨ New Voice Note'),
        actions: [
          IconButton(
            tooltip: 'Pin Note',
            icon: Icon(
              _pinned ? Icons.star_rounded : Icons.star_outline_rounded,
              color: _pinned ? Colors.amber : null,
            ),
            onPressed: () => setState(() => _pinned = !_pinned),
          ),
          TextButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.check),
            label: Text(
              isEdit ? 'Update' : 'Save',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: widget.folders.contains(_folder)
                      ? _folder
                      : widget.folders.first,
                  decoration: const InputDecoration(
                    labelText: '📁 Save to Folder',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: widget.folders
                      .map(
                        (f) => DropdownMenuItem(
                          value: f,
                          child: Text(f, overflow: TextOverflow.ellipsis),
                        ),
                      )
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
              child: Text(
                '$words words • ${_contentCtrl.text.length} chars',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
              ),
            ),
          ),
          const SizedBox(height: 8),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor:
                  _isListening ? Colors.red : const Color(0xFF059669),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            onPressed: _toggleMic,
            icon: Icon(_isListening ? Icons.stop_circle : Icons.mic),
            label: Text(
              _isListening
                  ? 'Listening... Tap to Stop'
                  : 'Speak Now (தமிழ் / EN)',
            ),
          ),
          const SizedBox(height: 16),
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '⏰ Real Alarm & 📅 Calendar Reminder',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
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
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.amber.shade700,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () =>
                              triggerNativeAlarm(context, dt, _titleCtrl.text.trim()),
                          icon: const Icon(Icons.alarm_add_rounded, size: 18),
                          label: const Text('Set Phone Alarm'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2563EB),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => triggerNativeCalendarEvent(
                            context,
                            dt,
                            _titleCtrl.text.trim(),
                            _contentCtrl.text.trim(),
                          ),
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
