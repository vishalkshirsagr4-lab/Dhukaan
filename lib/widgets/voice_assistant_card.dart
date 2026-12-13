

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../data/local_database.dart';
import '../data/merchant_repository.dart';
import '../data/voice_ledger_parser.dart';

/// Home-screen voice helper. Speech is interpreted on-device by the platform
/// speech service, and ledger changes require explicit confirmation.
class VoiceAssistantCard extends StatefulWidget {
  const VoiceAssistantCard({
    super.key,
    required this.onOpenSection,
    required this.onChanged,
  });

  final ValueChanged<int> onOpenSection;
  final Future<void> Function() onChanged;

  @override
  State<VoiceAssistantCard> createState() => _VoiceAssistantCardState();
}

class _VoiceAssistantCardState extends State<VoiceAssistantCard> {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final TextEditingController _text = TextEditingController();
  List<stt.LocaleName> _locales = [];
  String? _localeId;
  bool _ready = false;
  bool _loadingLocales = false;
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
        if (mounted)
          setState(() {
            _listening = false;
            _message = error.errorMsg;
          });
      },
    );
    if (!available) {
      throw StateError(
          'Speech recognition is unavailable. Check microphone permission and the phone speech service.');
    }
    final locales = await _speech.locales();
    final supported = locales.where((item) {
      final id = item.localeId.toLowerCase();
      return id.startsWith('kn') || id.startsWith('hi') || id.startsWith('en');
    }).toList();
    if (supported.isEmpty) {
      throw StateError(
          'Install a Kannada, Hindi or English speech language in your phone settings.');
    }
    if (!mounted) return;
    setState(() {
      _locales = supported;
      _ready = true;
    });
  }

  Future<void> _loadSpeechLanguages() async {
    if (_ready || _loadingLocales) return;
    setState(() {
      _loadingLocales = true;
      _message = null;
    });
    try {
      await _initialize();
      if (mounted) {
        setState(
          () => _message = 'Choose a language, then tap Speak to start.',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _message = error.toString().replaceFirst('Bad state: ', '');
        });
      }
    } finally {
      if (mounted) setState(() => _loadingLocales = false);
    }
  }

  int? _sectionFor(String value) {
    final text = value.toLowerCase();
    if (text.contains('customer') ||
        text.contains('ग्राहक') ||
        text.contains('ಗ್ರಾಹಕ')) return 1;
    if (text.contains('khata') ||
        text.contains('ledger') ||
        text.contains('उधार') ||
        text.contains('ಖಾತೆ')) return 2;
    if (text.contains('stock') ||
        text.contains('inventory') ||
        text.contains('स्टॉक') ||
        text.contains('ಸ್ಟಾಕ್')) return 3;
    if (text.contains('bill') ||
        text.contains('billing') ||
        text.contains('बिल') ||
        text.contains('ಬಿಲ್')) return 4;
    if (text.contains('report') ||
        text.contains('रिपोर्ट') ||
        text.contains('ವರದಿ')) return 5;
    if (text.contains('reminder') ||
        text.contains('याद') ||
        text.contains('ಜ್ಞಾಪನೆ')) return 6;
    if (text.contains('activity') ||
        text.contains('audit') ||
        text.contains('इतिहास') ||
        text.contains('ಇತಿಹಾಸ')) return 7;
    if (text.contains('sync') ||
        text.contains('backup') ||
        text.contains('सिंक') ||
        text.contains('ಸಿಂಕ್')) return 8;
    if (text.contains('voice note') ||
        text.contains('आवाज़ नोट') ||
        text.contains('ಧ್ವನಿ ಟಿಪ್ಪಣಿ')) return 9;
    return null;
  }

  Future<void> _toggleListening() async {
    if (!_ready) {
      await _loadSpeechLanguages();
      if (mounted && _ready) {
        setState(
          () => _message = 'Choose a language, then tap Speak to start.',
        );
      }
      return;
    }
    setState(() => _message = null);
    try {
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
            _text.selection =
                TextSelection.collapsed(offset: _text.text.length);
            _suggestedTab = _sectionFor(_text.text);
          });
        },
      );
    } catch (error) {
      if (mounted)
        setState(() {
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
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      final db = await LocalDatabase.instance.database;
      final now = DateTime.now().toUtc().toIso8601String();
      final operationId = LocalDatabase.instance.newOperationId();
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
      setState(() => _message =
          'Saved on this device. It will be included in cloud backup; pending sync is available in Cloud sync.');
    } catch (error) {
      if (mounted)
        setState(() => _message = 'Could not save voice note: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reviewLedgerEntry() async {
    setState(() {
      _saving = true;
      _message = null;
    });
    var saved = false;
    try {
      final transcript = _text.text.trim();
      final db = await LocalDatabase.instance.database;
      final customers = await db.query('customers');
      if (customers.isEmpty) {
        setState(
            () => _message = 'Add a customer before recording a khata entry.');
        return;
      }
      final command = VoiceLedgerParser.parse(
        transcript: transcript,
        customers: customers,
      );
      if (command == null) {
        setState(() => _message =
            'Could not match one saved customer, one amount, and one credit or payment action. Edit the transcript and try again.');
        return;
      }

      final isCredit = command.type == VoiceLedgerEntryType.credit;
      final money = NumberFormat.currency(
        locale: 'en_IN',
        symbol: '₹',
        decimalDigits: 2,
      ).format(command.amountPaise / 100);
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirm khata entry'),
          content: Text(
            '${command.customerName}\n'
            '${isCredit ? 'Credit given — increases due' : 'Payment received — reduces due'}\n'
            '$money',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirm and save'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      await MerchantRepository.instance.addLedgerEntry(
        customerId: command.customerId,
        type: isCredit ? 'credit' : 'payment',
        amountPaise: command.amountPaise,
        note: 'Voice command',
      );
      saved = true;
      if (!mounted) return;
      await widget.onChanged();
      if (!mounted) return;
      _text.clear();
      setState(() {
        _suggestedTab = null;
        _message = 'Khata entry saved for ${command.customerName}.';
      });
    } catch (error) {
      if (mounted) {
        setState(() => _message = saved
            ? 'Entry saved, but the dashboard could not refresh: $error'
            : 'Could not save khata entry: $error');
      }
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
                child: Icon(Icons.graphic_eq_rounded,
                    color: colors.onPrimaryContainer),
              ),
              const SizedBox(width: 12),
              const Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Dhukaan Voice Assistant',
                      style:
                          TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                  SizedBox(height: 2),
                  Text('Speak in Kannada, Hindi or English'),
                ],
              )),
              if (_listening) const Badge(label: Text('Listening')),
            ]),
            const SizedBox(height: 14),
            if (_locales.isEmpty)
              OutlinedButton.icon(
                onPressed: _loadingLocales ? null : _loadSpeechLanguages,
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
                value: _localeId,
                decoration: const InputDecoration(
                  labelText: 'Speech language',
                  hintText: 'Choose a language',
                ),
                items: _locales
                    .map((item) => DropdownMenuItem(
                          value: item.localeId,
                          child: Text(_languageLabel(item.localeId)),
                        ))
                    .toList(),
                onChanged: _listening
                    ? null
                    : (value) => setState(() => _localeId = value),
              ),
              const SizedBox(height: 6),
              Text(
                'Only languages available in your phone speech service are listed. Add Hindi or Kannada in phone speech settings if missing.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_locales.isNotEmpty) const SizedBox(height: 10),
            TextField(
              controller: _text,
              minLines: 2,
              maxLines: 4,
              onChanged: (value) =>
                  setState(() => _suggestedTab = _sectionFor(value)),
              decoration: const InputDecoration(
                hintText:
                    'Try “Ravi paid 500”, “रवि ने 500 दिए”, or “ರವಿ 500 ಕೊಟ್ಟರು”.',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                  child: FilledButton.icon(
                onPressed:
                    _saving ||
                            !_ready ||
                            _localeId == null ||
                            _loadingLocales
                        ? null
                        : _toggleListening,
                icon: Icon(_listening ? Icons.stop_rounded : Icons.mic_rounded),
                label: Text(_listening ? 'Stop' : 'Speak'),
              )),
              const SizedBox(width: 8),
              Expanded(
                  child: OutlinedButton.icon(
                onPressed:
                    _saving || _text.text.trim().isEmpty ? null : _saveNote,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.save_outlined),
                label: const Text('Save note'),
              )),
            ]),
            if (_text.text.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _saving ? null : _reviewLedgerEntry,
                icon: const Icon(Icons.account_balance_wallet_outlined),
                label: const Text('Review account entry'),
              ),
            ],
            if (_suggestedTab != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => widget.onOpenSection(_suggestedTab!),
                icon: const Icon(Icons.open_in_new),
                label: Text('Open ${const [
                  'Home',
                  'Customers',
                  'Khata',
                  'Inventory',
                  'Billing',
                  'Reports',
                  'Reminders',
                  'Activity',
                  'Cloud sync',
                  'Voice notes'
                ][_suggestedTab!]}'),
              ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 8),
              Text(_message!, style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 6),
            Text(
              'Credit increases the customer’s due; payment reduces it. Review and confirm every voice entry before it is saved.',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
