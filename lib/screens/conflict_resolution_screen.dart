import 'dart:convert';

import 'package:flutter/material.dart';

class ConflictResolutionScreen extends StatefulWidget {
  const ConflictResolutionScreen({
    super.key,
    required this.localData,
    required this.serverData,
    required this.onKeepDevice,
    required this.onKeepServer,
    this.canKeepServer = true,
  });

  final Map<String, Object?> localData;
  final Map<String, Object?> serverData;
  final Future<void> Function() onKeepDevice;
  final Future<void> Function() onKeepServer;
  final bool canKeepServer;

  @override
  State<ConflictResolutionScreen> createState() =>
      _ConflictResolutionScreenState();
}

class _ConflictResolutionScreenState extends State<ConflictResolutionScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _resolve(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not apply this choice: $error';
        });
      }
    }
  }

  Widget _dataCard({
    required String title,
    required Map<String, Object?> data,
    required Color color,
  }) {
    return Card(
      color: color.withAlpha(20),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w800)),
            const Divider(),
            Expanded(
              child: SingleChildScrollView(
                child: SelectableText(
                  const JsonEncoder.withIndent('  ').convert(data),
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Resolve data conflict')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Choose which version to keep. This action may replace data on one side.',
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth >= 640) {
                      return Row(
                        children: [
                          Expanded(
                            child: _dataCard(
                              title: 'YOUR DEVICE',
                              data: widget.localData,
                              color: Colors.red.shade700,
                            ),
                          ),
                          Expanded(
                            child: _dataCard(
                              title: 'CLOUD SERVER',
                              data: widget.serverData,
                              color: Colors.blue.shade700,
                            ),
                          ),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        Expanded(
                          child: _dataCard(
                            title: 'YOUR DEVICE',
                            data: widget.localData,
                            color: Colors.red.shade700,
                          ),
                        ),
                        Expanded(
                          child: _dataCard(
                            title: 'CLOUD SERVER',
                            data: widget.serverData,
                            color: Colors.blue.shade700,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                ),
              if (!widget.canKeepServer)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'The server returned a validation reason, not an authoritative record. Keeping the server copy is unavailable.',
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : () => _resolve(widget.onKeepDevice),
                      child: const Text('Keep My Device'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy || !widget.canKeepServer
                          ? null
                          : () => _resolve(widget.onKeepServer),
                      child: const Text('Keep Server'),
                    ),
                  ),
                ],
              ),
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }
}
