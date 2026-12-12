import 'dart:math';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../data/local_database.dart';

/// Home-screen voice helper. Speech is interpreted on-device by the platform
/// speech service; it never performs a financial mutation automatically.
class VoiceAssistantCard extends StatefulWidget {
  const VoiceAssistantCard({
    super.key,
    required this.onOpenSection,
  });

  final ValueChanged<int> onOpenSection;

  @override
  State<VoiceAssistantCard> createState() => _VoiceAssistantCardState();
}

class _VoiceAssistantCardState extends State<VoiceAssistantCard> {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final TextEditingController _text = TextEditingController();
  List<stt.LocaleName> _locales = [];
  String? _localeId;
  bool _ready = false;
  bool _listening = false;
  bool _saving = false;
  String? _message;
  int? _suggestedTab;

  @override
  void dispose() {
    _speech.stop();
    _text.dispose();
    super.dispose();
  }

  String _languageLabel(String id) {
    final value = id.toLowerCase();
    if (value.startsWith('kn')) return 'ಕನ್ನಡ · Kannada';
    if (value.startsWith('hi')) return 'हिन्दी · Hindi';
    return 'English';
  }

  Future<void> _initialize() async {
    if (_ready) return;
    final available = await _speech.initialize(
      onStatus: (status) {
        if (mounted) setState(() => _listening = status == 'listening');
      },
      onError: (error) {
        if (mounted) setState(() {
          _listening = false;
          _message = error.errorMsg;
        });
      },
    );
    if (!available) {
      throw StateError('Speech recognition is unavailable. Check microphone permission and the phone speech service.');
    }
    final locales = await _speech.locales();
    final supported = locales.where((item) {
      final id = item.localeId.toLowerCase();
      return id.startsWith('kn') || id.startsWith('hi') || id.startsWith('en');
    }).toList();
    if (supported.isEmpty) {
      throw StateError('Install a Kannada, Hindi or English speech language in your phone settings.');
    }
    if (!mounted) return;
    setState(() {
      _locales = supported;
      _localeId ??= supported.firstWhere(
        (item) => item.localeId.toLowerCase().startsWith('en'),
        orElse: () => supported.first,
      ).localeId;
      _ready = true;
    });
  }

  int? _sectionFor(String value) {
    final text = value.toLowerCase();
    if (text.contains('customer') || text.contains('ग्राहक') || text.contains('ಗ್ರಾಹಕ')) return 1;
    if (text.contains('khata') || text.contains('ledger') || text.contains('उधार') || text.contains('ಖಾತೆ')) return 2;
    if (text.contains('stock') || text.contains('inventory') || text.contains('स्टॉक') || text.contains('ಸ್ಟಾಕ್')) return 3;
    if (text.contains('bill') || text.contains('billing') || text.contains('बिल') || text.contains('ಬಿಲ್')) return 4;
    if (text.contains('report') || text.contains('रिपोर्ट') || text.contains('ವರದಿ')) return 5;
    if (text.contains('reminder') || text.contains('याद') || text.contains('ಜ್ಞಾಪನೆ')) return 6;
    if (text.contains('activity') || text.contains('audit') || text.contains('इतिहास') || text.contains('ಇತಿಹಾಸ')) return 7;
    if (text.contains('sync') || text.contains('backup') || text.contains('सिंक') || text.contains('ಸಿಂಕ್')) return 8;
    if (text.contains('voice note') || text.contains('आवाज़ नोट') || text.contains('ಧ್ವನಿ ಟಿಪ್ಪಣಿ')) return 9;
    return null;
  }

  Future<void> _toggleListening() async {
    setState(() => _message = null);
    try {
      await _initialize();
      if (_listening) {
        await _speech.stop();
        if (mounted) setState(() => _listening = false);
        return;
      }
      final locale = _localeId;
      if (locale == null) throw StateError('Choose a language first.');
      await _speech.listen(
        localeId: locale,
        listenFor: const Duration(seconds: 45),
        pauseFor: const Duration(seconds: 3),
        onResult: (result) {
          if (!mounted) return;
          setState(() {
            _text.text = result.recognizedWords;
            _text.selection = TextSelection.collapsed(offset: _text.text.length);
            _suggestedTab = _sectionFor(_text.text);
          });
        },
      );
    } catch (error) {
      if (mounted) setState(() {
        _listening = false;
        _message = error.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  Future<void> _saveNote() async {
    final transcript = _text.text.trim();
    final language = _localeId;
    if (transcript.isEmpty || language == null) {
      setState(() => _message = 'Speak or type a note before saving.');
      return;
    }
    setState(() { _saving = true; _message = null; });
    try {
      final db = await LocalDatabase.instance.database;
      final now = DateTime.now().toUtc().toIso8601String();
      final operationId = 'voice-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
      await db.transaction((txn) async {
        final id = await txn.insert('voice_notes', {
          'transcript': transcript,
          'language_code': language,
          'created_at': now,
        });
        await LocalDatabase.instance.audit(
          txn,
          entityType: 'voice_note',
          entityId: id,
          action: 'created',
          details: 'Voice assistant note saved',
          after: {'transcript': transcript, 'language_code': language},
          createdAt: now,
        );
        await LocalDatabase.instance.enqueue(
          txn,
          operationId: operationId,
          entityType: 'voice_note',
          entityId: '$id',
          operation: 'create',
          payload: {
            'id': id,
            'transcript': transcript,
            'language_code': language,
          },
          createdAt: now,
        );
      });
      if (!mounted) return;
      _text.clear();
      setState(() => _suggestedTab = null);
      setState(() => _message = 'Saved on this device. It will be included in cloud backup; pending sync is available in Cloud sync.');
    } catch (error) {
      if (mounted) setState(() => _message = 'Could not save voice note: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              CircleAvatar(
                backgroundColor: colors.primaryContainer,
                child: Icon(Icons.graphic_eq_rounded, color: colors.onPrimaryContainer),
              ),
              const SizedBox(width: 12),
              const Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Dhukaan Voice Assistant', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                  SizedBox(height: 2),
                  Text('Speak in Kannada, Hindi or English'),
                ],
              )),
              if (_listening) const Badge(label: Text('Listening')),
            ]),
            const SizedBox(height: 14),
            if (_locales.isNotEmpty)
              DropdownButtonFormField<String>(
                value: _localeId,
                decoration: const InputDecoration(labelText: 'Speech language'),
                items: _locales.map((item) => DropdownMenuItem(
                  value: item.localeId,
                  child: Text(_languageLabel(item.localeId)),
                )).toList(),
                onChanged: _listening ? null : (value) => setState(() => _localeId = value),
              ),
            if (_locales.isNotEmpty) const SizedBox(height: 10),
            TextField(
              controller: _text,
              minLines: 2,
              maxLines: 4,
              onChanged: (value) => setState(() => _suggestedTab = _sectionFor(value)),
              decoration: const InputDecoration(
                hintText: 'Tap the microphone and speak, or type a request…',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: FilledButton.icon(
                onPressed: _saving ? null : _toggleListening,
                icon: Icon(_listening ? Icons.stop_rounded : Icons.mic_rounded),
                label: Text(_listening ? 'Stop' : 'Speak'),
              )),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(
                onPressed: _saving || _text.text.trim().isEmpty ? null : _saveNote,
                icon: _saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.save_outlined),
                label: const Text('Save note'),
              )),
            ]),
            if (_suggestedTab != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => widget.onOpenSection(_suggestedTab!),
                icon: const Icon(Icons.open_in_new),
                label: Text('Open ${const ['Home','Customers','Khata','Inventory','Billing','Reports','Reminders','Activity','Cloud sync','Voice notes'][_suggestedTab!]}'),
              ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 8),
              Text(_message!, style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 6),
            Text(
              'Voice commands only suggest a screen to open. They never create bills, payments or stock changes without your confirmation.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
