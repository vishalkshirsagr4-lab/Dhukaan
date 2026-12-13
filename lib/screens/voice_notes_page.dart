import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../data/local_database.dart';
import '../data/deepseek_service.dart';

class VoiceNotesPage extends StatefulWidget {
  const VoiceNotesPage({super.key});

  @override
  State<VoiceNotesPage> createState() => _VoiceNotesPageState();
}

class _VoiceNotesPageState extends State<VoiceNotesPage> {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final TextEditingController _draft = TextEditingController();
  List<stt.LocaleName> _locales = [];
  List<Map<String, Object?>> _notes = [];
  String? _selectedLocale;
  bool _initialized = false;
  bool _loadingLocales = false;
  bool _listening = false;
  bool _saving = false;
  bool _improving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadNotes();
  }

  @override
  void dispose() {
    _speech.stop();
    _draft.dispose();
    super.dispose();
  }

  Future<void> _loadNotes() async {
    try {
      final db = await LocalDatabase.instance.database;
      final rows = await db.query('voice_notes', orderBy: 'created_at DESC', limit: 100);
      if (mounted) setState(() => _notes = rows);
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not load saved voice notes: $error');
    }
  }

  Future<void> _prepareSpeech() async {
    if (_initialized) return;
    final available = await _speech.initialize(
      onStatus: (status) {
        if (mounted) setState(() => _listening = status == 'listening');
      },
      onError: (error) {
        if (mounted) setState(() {
          _listening = false;
          _error = error.errorMsg;
        });
      },
    );
    if (!available) {
      throw StateError('Speech recognition is not available. Check that a speech service is installed and microphone permission is allowed.');
    }
    final all = await _speech.locales();
    final supported = all.where((locale) {
      final id = locale.localeId.toLowerCase();
      return id.startsWith('kn') || id.startsWith('hi') || id.startsWith('en');
    }).toList();
    if (supported.isEmpty) {
      throw StateError('Kannada, Hindi or English speech packages are not available on this device. Add the language in your phone speech settings.');
    }
    if (!mounted) return;
    setState(() {
      _locales = supported;
      _initialized = true;
    });
  }

  Future<void> _loadSpeechLanguages() async {
    if (_initialized || _loadingLocales) return;
    setState(() {
      _loadingLocales = true;
      _error = null;
    });
    try {
      await _prepareSpeech();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString().replaceFirst('Bad state: ', '');
        });
      }
    } finally {
      if (mounted) setState(() => _loadingLocales = false);
    }
  }

  Future<void> _toggleListening() async {
    if (!_initialized) {
      await _loadSpeechLanguages();
      return;
    }
    setState(() => _error = null);
    try {
      if (_listening) {
        await _speech.stop();
        if (mounted) setState(() => _listening = false);
        return;
      }
      final localeId = _selectedLocale;
      if (localeId == null) throw StateError('Choose a speech language first.');
      await _speech.listen(
        localeId: localeId,
        onResult: (result) {
          if (!mounted) return;
          setState(() {
            _draft.text = result.recognizedWords;
            _draft.selection = TextSelection.collapsed(offset: _draft.text.length);
          });
        },
      );
    } catch (error) {
      if (mounted) setState(() {
        _listening = false;
        _error = error.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  Future<void> _improveTranscript() async {
    if (_draft.text.trim().isEmpty || _selectedLocale == null) {
      setState(() => _error = 'Recognize or enter some text first.');
      return;
    }
    setState(() { _improving = true; _error = null; });
    try {
      final improved = await DeepSeekService.instance.improveTranscript(
        text: _draft.text,
        language: _selectedLocale!,
      );
      if (!mounted) return;
      setState(() => _draft.text = improved);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('AI suggestion added. Review it before saving.')),
      );
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _improving = false);
    }
  }

  Future<void> _saveTranscript() async {
    final transcript = _draft.text.trim();
    if (transcript.isEmpty || _selectedLocale == null) {
      setState(() => _error = 'Speak or type a note before saving.');
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      final db = await LocalDatabase.instance.database;
      final now = DateTime.now().toUtc().toIso8601String();
      await db.transaction((txn) async {
        final id = await txn.insert('voice_notes', {
          'transcript': transcript,
          'language_code': _selectedLocale!,
          'created_at': now,
        });
        await LocalDatabase.instance.audit(
          txn,
          entityType: 'voice_note',
          entityId: id,
          action: 'created',
          details: 'Voice transcript saved',
          createdAt: now,
        );
        await txn.insert('sync_queue', {
          'operation_id': LocalDatabase.instance.newOperationId(),
          'entity_type': 'voice_note',
          'entity_id': '$id',
          'operation': 'create',
          'payload_json': jsonEncode({
            'id': id,
            'transcript': transcript,
            'language_code': _selectedLocale!,
          }),
          'created_at': now,
        });
      });
      if (!mounted) return;
      _draft.clear();
      await _loadNotes();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Voice note saved on this device.')),
      );
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not save note: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }


  String _languageLabel(String id) {
    final lower = id.toLowerCase();
    if (lower.startsWith('kn')) return 'ಕನ್ನಡ · Kannada';
    if (lower.startsWith('hi')) return 'हिन्दी · Hindi';
    return 'English';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Voice to text', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text('Speak in Kannada, Hindi or English. Review the recognized words before saving.'),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_locales.isEmpty)
                    OutlinedButton.icon(
                      onPressed:
                          _loadingLocales ? null : _loadSpeechLanguages,
                      icon: _loadingLocales
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.language),
                      label: Text(
                        _loadingLocales
                            ? 'Loading speech languages…'
                            : 'Load speech languages',
                      ),
                    )
                  else ...[
                    DropdownButtonFormField<String>(
                      value: _selectedLocale,
                      decoration: const InputDecoration(
                        labelText: 'Speech language',
                        hintText: 'Choose a language',
                      ),
                      items: _locales.map((locale) => DropdownMenuItem(
                        value: locale.localeId,
                        child: Text(_languageLabel(locale.localeId)),
                      )).toList(),
                      onChanged: _listening ? null : (value) => setState(() => _selectedLocale = value),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Only languages available in your phone speech service are listed. Add Hindi or Kannada in phone speech settings if missing.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 14),
                  TextField(
                    controller: _draft,
                    minLines: 3,
                    maxLines: 7,
                    decoration: const InputDecoration(
                      labelText: 'Recognized text',
                      hintText: 'Your speech will appear here. You can edit it before saving.',
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: !_initialized ||
                            _selectedLocale == null ||
                            _loadingLocales
                        ? null
                        : _toggleListening,
                    icon: Icon(_listening ? Icons.stop_circle_outlined : Icons.mic_none_rounded),
                    label: Text(_listening ? 'Stop listening' : 'Start speaking'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _improving || _listening ? null : _improveTranscript,
                    icon: _improving
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_awesome_outlined),
                    label: Text(_improving ? 'Checking with AI…' : 'Improve transcript with AI'),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'AI assistance sends this transcript to DeepSeek through Dhukaan’s server. Use it only when you choose this button.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _saving ? null : _saveTranscript,
                    icon: _saving
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.save_outlined),
                    label: Text(_saving ? 'Saving…' : 'Save transcript'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text('Saved voice notes', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (_notes.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No voice notes saved yet.')))
          else
            ..._notes.map((note) => Card(
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.mic_none)),
                title: Text(note['transcript'] as String),
                subtitle: Text('${_languageLabel(note['language_code'] as String)} · ${note['created_at']}'),
              ),
            )),
        ],
      ),
    );
  }
}
