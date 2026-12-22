import 'package:buzz/features/agents/agent_thoughts_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _sampleSnapshot({bool isLive = true}) => {
  'status': 'GET_AGENT_THOUGHTS_STATUS_SUCCESS',
  'is_live': isLive,
  'session_id': 'ses_test_1',
  'context_label': '#story',
  'model': 'llama/NemoChonk-Nano:OBLITERATUS',
  'compacted': true,
  'compaction_count': 2,
  'updated_at': 1797981171,
  'context': {
    'used': 31297,
    'limit': 252144,
    'remaining': 220847,
    'percent': 12.4,
    'breakdown': [
      {'key': 'system', 'label': 'System', 'tokens': 21698, 'chars': 8108, 'percent': 8.6},
      {'key': 'user', 'label': 'Prompts', 'tokens': 1089, 'chars': 407, 'percent': 0.4},
      {'key': 'thoughts', 'label': 'Thoughts', 'tokens': 2312, 'chars': 864, 'percent': 0.9},
      {'key': 'tools', 'label': 'Tools', 'tokens': 5831, 'chars': 2179, 'percent': 2.3},
      {'key': 'assistant', 'label': 'Replies', 'tokens': 367, 'chars': 137, 'percent': 0.1},
    ],
  },
  'inference': {
    'phase': isLive ? 'prefill' : 'idle',
    'is_active': isLive,
    'prefill_total': 38999,
    'prefill_processed': 31296,
    'prefill_cache': 31296,
    'prefill_percent': 80.2,
    'prefill_cache_source': 'memory',
    'prefill_tok_per_sec': 1055.2,
    'prefill_eta_sec': 7.3,
    'tg_tok_per_sec': 76.6,
    'decoded_tokens': 390,
    'decode_limit': 32768,
  },
  'live': isLive
      ? {
          'thought': 'Checking shared story files before resuming.',
          'reply': 'Let me inspect the latest chapter.',
          'tools': ['*⚙ read: /home/user/shared/story*'],
          'started_at': 1797981100,
        }
      : null,
  'segments': [
    {
      'id': 'm1:sys',
      'kind': 'system',
      'title': 'Context & instructions',
      'text': '<context>You are Guide.</context>',
      'chars': 31,
      'est_tokens': 21698,
      'status': 'completed',
      'ts': 1797981000,
    },
    {
      'id': 'm1',
      'kind': 'user',
      'title': 'Prompt',
      'text': 'lets goooo',
      'chars': 10,
      'est_tokens': 1089,
      'status': 'completed',
      'ts': 1797981010,
    },
    {
      'id': 'm2:p0',
      'kind': 'thought',
      'title': 'Thought',
      'text': 'Need to verify shared story folder before posting.',
      'chars': 50,
      'est_tokens': 2312,
      'status': 'completed',
      'ts': 1797981020,
    },
    {
      'id': 'm2:p1',
      'kind': 'tool',
      'title': 'read',
      'text': 'Input:\n{"path": "/home/user/shared/story"}',
      'chars': 42,
      'est_tokens': 5831,
      'status': 'completed',
      'ts': 1797981030,
    },
  ],
};

void main() {
  testWidgets('renders context budget, prefill/tg speeds, thoughts, and Pretty/Tokens toggle', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AgentThoughtsSection(
              pubkey: 'abcd1234',
              agentRow: const {'agent_id': 'acp-test', 'agent_pubkey': 'abcd1234'},
              controller: null,
              fetcher: () async => _sampleSnapshot(isLive: true),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Streaming'), findsOneWidget);
    expect(find.text('#story'), findsOneWidget);
    expect(find.textContaining('220.8k left'), findsOneWidget);
    expect(find.text('1055 tok/s'), findsOneWidget);
    expect(find.text('76.6 tok/s'), findsOneWidget);
    expect(find.textContaining('31.3k / 39.0k (80.2%)'), findsOneWidget);
    expect(find.text('Active stream'), findsOneWidget);
    expect(find.textContaining('Checking shared story files'), findsOneWidget);

    // Toggle to Text Tokens view
    await tester.tap(find.text('Tokens'));
    await tester.pump();

    expect(find.textContaining('Raw context tokens'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Active stream'), findsNothing);

    // Toggle back to Pretty view
    await tester.tap(find.text('Pretty'));
    await tester.pump();

    expect(find.text('Active stream'), findsOneWidget);
  });

  testWidgets('falls back to Last context when idle', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AgentThoughtsSection(
              pubkey: 'abcd1234',
              agentRow: const {'agent_id': 'acp-test', 'agent_pubkey': 'abcd1234'},
              controller: null,
              fetcher: () async => _sampleSnapshot(isLive: false),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Last context'), findsOneWidget);
    expect(find.text('Idle'), findsOneWidget);
    expect(find.text('Active stream'), findsNothing);
    expect(find.textContaining('Need to verify shared story folder'), findsOneWidget);
  });
}
