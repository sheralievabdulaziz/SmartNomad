import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api_client.dart';
import '../../state/profile.dart';
import '../../state/providers.dart';

class ChatEntry {
  const ChatEntry({required this.fromUser, required this.text, this.response, this.offline = false});
  final bool fromUser;
  final String text;
  final Map<String, dynamic>? response;
  final bool offline;
}

/// Which offline answer to give (no LLM, no network): emergency / packing / altitude / default.
String offlineIntent(String text) {
  final t = text.toLowerCase();
  bool any(List<String> keys) => keys.any(t.contains);
  if (any(['sos', 'help', 'emergency', 'injur', 'lost', 'помог', 'спас', 'травм', 'заблуд', 'жардам', 'куткар', 'адаш'])) {
    return 'emergency';
  }
  if (any(['altitude', 'ams', 'горн', 'высот', 'тоо оору', 'бийиктик'])) return 'altitude';
  if (any(['pack', 'gear', 'bring', 'взять', 'снаряж', 'собра', 'жабдык', 'алып'])) return 'packing';
  return 'default';
}

class ChatNotifier extends Notifier<List<ChatEntry>> {
  bool busy = false;

  @override
  List<ChatEntry> build() => const [];

  /// Sends [text] to `/api/ai/chat`. Returns the offline intent when there is no connection
  /// (the UI renders a localized offline answer).
  Future<void> send(String text, String lang) async {
    final msg = text.trim();
    if (msg.isEmpty || busy) return;
    busy = true;
    state = [...state, ChatEntry(fromUser: true, text: msg)];
    final history = [
      for (final e in state.length > 11 ? state.sublist(state.length - 11, state.length - 1) : state.sublist(0, state.length - 1))
        if (!e.offline) {'role': e.fromUser ? 'user' : 'assistant', 'content': e.text},
    ];
    try {
      if (!ref.read(connectivityProvider).isOnline) throw ApiException('offline');
      final res = await ref.read(apiClientProvider).chat(
            message: msg,
            language: lang,
            profile: ref.read(profileProvider)?.toAiProfile(),
            history: history,
          );
      state = [...state, ChatEntry(fromUser: false, text: res['reply'] as String? ?? '', response: res)];
    } on ApiException catch (_) {
      state = [...state, ChatEntry(fromUser: false, text: offlineIntent(msg), offline: true)];
    } finally {
      busy = false;
    }
  }

  void clear() => state = const [];
}

final chatProvider = NotifierProvider<ChatNotifier, List<ChatEntry>>(ChatNotifier.new);
