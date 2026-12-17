import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';

void main() {
  runApp(const YugasDiaryApp());
}

class DiaryEntry {
  final String id;
  String title;
  String content;
  String lang;
  String reminderNote;
  String createdAt;
  String updatedAt;

  DiaryEntry({
    required this.id,
    required this.title,
    required this.content,
    required this.lang,
    required this.reminderNote,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'content': content,
        'lang': lang,
        'reminderNote': reminderNote,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  factory DiaryEntry.fromJson(Map<String, dynamic> j) => DiaryEntry(
        id: j['id'] ?? '',
        title: j['title'] ?? '',
        content: j['content'] ?? '',
        lang: j['lang'] ?? 'ta-IN',
        reminderNote: j['reminderNote'] ?? '',
        createdAt: j['createdAt'] ?? '',
        updatedAt: j['updatedAt'] ?? '',
      );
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
        colorSchemeSeed: const Color(0xFF059669),
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF10B981),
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
  static const String _pinKey = 'yugas_diary_pin_v1';

  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();

  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _contentCtrl = TextEditingController();
  final TextEditingController _reminderCtrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();

  List<DiaryEntry> _entries = [];
  String _selectedLang = 'ta-IN';
  bool _isListening = false;
  bool _speechReady = false;
  String? _editingId;
  String _searchQuery = '';
  String _savedPin = '';
  bool _unlocked = true;

  @override
  void initState() {
    super.initState();
    _initAll();
  }

  Future<void> _initAll() async {
    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getString(_pinKey) ?? '';
    final raw = prefs.getString(_entriesKey);
    List<DiaryEntry> loaded = [];
    if (raw != null && raw.isNotEmpty) {
      final list = jsonDecode(raw) as List<dynamic>;
      loaded = list.map((e) => DiaryEntry.fromJson(e as Map<String, dynamic>)).toList();
    }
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
    setState(() {
      _entries = loaded;
      _savedPin = pin;
      _unlocked = pin.isEmpty;
    });
  }

  Future<void> _persistEntries() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_entriesKey, jsonEncode(_entries.map((e) => e.toJson()).toList()));
  }

  String _nowLabel() {
    final n = DateTime.now();
    final hh = n.hour > 12 ? n.hour - 12 : (n.hour == 0 ? 12 : n.hour);
    final am = n.hour >= 12 ? 'PM' : 'AM';
    final mm = n.minute.toString().padLeft(2, '0');
    return '${n.day.toString().padLeft(2, '0')}/${n.month.toString().padLeft(2, '0')}/${n.year} • $hh:$mm $am';
  }

  Future<void> _toggleMic() async {
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      return;
    }
    if (!_speechReady) {
      _speechReady = await _speech.initialize();
    }
    if (!_speechReady) {
      _toast('Mic permission தேவை — Settings-ல் Allow பண்ணுங்க');
      return;
    }
    final baseText = _contentCtrl.text.trim();
    setState(() => _isListening = true);
    await _speech.listen(
      localeId: _selectedLang,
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

  Future<void> _saveOrUpdateEntry() async {
    final content = _contentCtrl.text.trim();
    if (content.isEmpty) {
      _toast('முதலில் பேசி அல்லது டைப் பண்ணி குறிப்பு எழுதுங்க!');
      return;
    }
    final title = _titleCtrl.text.trim().isEmpty
        ? (content.length > 32 ? '${content.substring(0, 32)}...' : content)
        : _titleCtrl.text.trim();
    final reminder = _reminderCtrl.text.trim();
    final now = _nowLabel();

    setState(() {
      if (_editingId != null) {
        final idx = _entries.indexWhere((e) => e.id == _editingId);
        if (idx != -1) {
          _entries[idx].title = title;
          _entries[idx].content = content;
          _entries[idx].lang = _selectedLang;
          _entries[idx].reminderNote = reminder;
          _entries[idx].updatedAt = now;
        }
        _editingId = null;
        _toast('✅ குறிப்பு Update ஆகிவிட்டது!');
      } else {
        _entries.insert(
          0,
          DiaryEntry(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            title: title,
            content: content,
            lang: _selectedLang,
            reminderNote: reminder,
            createdAt: now,
            updatedAt: now,
          ),
        );
        _toast('💾 Diary குறிப்பு Save ஆகிவிட்டது!');
      }
      _titleCtrl.clear();
      _contentCtrl.clear();
      _reminderCtrl.clear();
    });
    await _persistEntries();
  }

  void _startEdit(DiaryEntry e) {
    setState(() {
      _editingId = e.id;
      _titleCtrl.text = e.title;
      _contentCtrl.text = e.content;
      _reminderCtrl.text = e.reminderNote;
      _selectedLang = e.lang;
    });
    _toast('✏️ Update mode — இப்போது மைக் அழுத்தி புதியதைச் சேர்க்கலாம்!');
  }

  void _cancelEdit() {
    setState(() {
      _editingId = null;
      _titleCtrl.clear();
      _contentCtrl.clear();
      _reminderCtrl.clear();
    });
  }

  Future<void> _deleteEntry(String id) async {
    setState(() => _entries.removeWhere((e) => e.id == id));
    await _persistEntries();
    _toast('🗑️ குறிப்பு நீக்கப்பட்டது');
  }

  Future<void> _speakEntry(DiaryEntry e) async {
    await _tts.stop();
    await _tts.setLanguage(e.lang);
    await _tts.setSpeechRate(0.48);
    await _tts.speak('${e.title}. ${e.content}');
  }

  Future<void> _exportBackup() async {
    if (_entries.isEmpty) {
      _toast('Backup எடுக்கக் குறிப்புகள் எதுவும் இல்லை');
      return;
    }
    final buf = StringBuffer("YUGA'S DIARY BACKUP\n====================\n\n");
    for (final e in _entries) {
      buf.writeln('📅 ${e.createdAt} (Updated: ${e.updatedAt})');
      buf.writeln('📝 ${e.title}');
      if (e.reminderNote.isNotEmpty) buf.writeln('⏰ Reminder: ${e.reminderNote}');
      buf.writeln(e.content);
      buf.writeln('----------------------------------------');
    }
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    _toast('📋 அனைத்து குறிப்புகளும் Clipboard-ல் Copy ஆகிவிட்டன!');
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
          decoration: const InputDecoration(hintText: '4-digit PIN (empty to remove)'),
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

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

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
                const Icon(Icons.lock_rounded, size: 54, color: Color(0xFF10B981)),
                const SizedBox(height: 12),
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
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () {
                    if (unlockCtrl.text.trim() == _savedPin) {
                      setState(() => _unlocked = true);
                    } else {
                      _toast('❌ Wrong PIN!');
                    }
                  },
                  child: const Text('Unlock Diary'),
                )
              ],
            ),
          ),
        ),
      );
    }

    final filtered = _entries.where((e) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return e.title.toLowerCase().contains(q) ||
          e.content.toLowerCase().contains(q) ||
          e.reminderNote.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text("🎙️ Yuga's Diary", style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'Light / Dark Theme',
            icon: Icon(widget.isDark ? Icons.light_mode : Icons.dark_mode),
            onPressed: widget.onToggleTheme,
          ),
          IconButton(tooltip: 'PIN Lock', icon: const Icon(Icons.lock_outline), onPressed: _showPinDialog),
          IconButton(tooltip: 'Backup Copy', icon: const Icon(Icons.copy_all), onPressed: _exportBackup),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _editingId == null ? '✨ புதிய குரல் குறிப்பு' : '✏️ குறிப்பை Update செய்கிறீர்கள்',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                      ),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(value: 'ta-IN', label: Text('தமிழ்')),
                          ButtonSegment(value: 'en-IN', label: Text('EN')),
                        ],
                        selected: {_selectedLang},
                        onSelectionChanged: (v) => setState(() => _selectedLang = v.first),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'தலைப்பு (Title - Optional)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _contentCtrl,
                    maxLines: 4,
                    decoration: InputDecoration(
                      labelText: 'இங்கே பேசி அல்லது டைப் பண்ணுங்க...',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _isListening ? Icons.stop_circle : Icons.mic,
                          color: _isListening ? Colors.red : const Color(0xFF10B981),
                          size: 30,
                        ),
                        onPressed: _toggleMic,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _reminderCtrl,
                    decoration: const InputDecoration(
                      labelText: '⏰ Reminder Note (எ.கா. நாளை 10 AM Call)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _isListening ? Colors.red : const Color(0xFF059669),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: _toggleMic,
                          icon: Icon(_isListening ? Icons.stop : Icons.mic),
                          label: Text(_isListening ? 'Listening... Stop' : 'Speak (தமிழ் / EN)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF4F46E5),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: _saveOrUpdateEntry,
                          icon: Icon(_editingId == null ? Icons.save : Icons.update),
                          label: Text(_editingId == null ? 'Save Note' : 'Update Note'),
                        ),
                      ),
                    ],
                  ),
                  if (_editingId != null)
                    TextButton(onPressed: _cancelEdit, child: const Text('Cancel Edit')),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _searchQuery = v.trim()),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'பழைய குறிப்புகளைத் தேடுங்க (Search)...',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('இன்னும் குறிப்புகள் எதுவும் இல்லை. மைக் அழுத்திப் பேசுங்கள்!')),
            )
          else
            ...filtered.map((e) => Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(e.title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            ),
                            IconButton(
                              tooltip: 'Read Aloud',
                              icon: const Icon(Icons.volume_up, color: Color(0xFF10B981)),
                              onPressed: () => _speakEntry(e),
                            ),
                            IconButton(
                              tooltip: 'Update / Add More',
                              icon: const Icon(Icons.edit_note, color: Color(0xFF38BDF8)),
                              onPressed: () => _startEdit(e),
                            ),
                            IconButton(
                              tooltip: 'Delete',
                              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                              onPressed: () => _deleteEntry(e.id),
                            ),
                          ],
                        ),
                        if (e.reminderNote.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.amber.withOpacity(0.18),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text('⏰ ${e.reminderNote}', style: const TextStyle(fontSize: 12, color: Colors.amber)),
                          ),
                        Text(e.content, style: const TextStyle(fontSize: 14, height: 1.4)),
                        const SizedBox(height: 6),
                        Text(
                          'Saved: ${e.createdAt} • Updated: ${e.updatedAt}',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                        ),
                      ],
                    ),
                  ),
                )),
        ],
      ),
    );
  }
}
