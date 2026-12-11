import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api_client.dart';
import '../../data/models/route.dart';
import '../../services/offline_knowledge.dart';
import '../../state/profile.dart';
import '../../state/providers.dart';
import '../../state/settings.dart';
import '../../state/trip.dart';

/// Where an assistant answer came from.
enum ChatSource { gemini, offlineBase }

class ChatEntry {
  const ChatEntry({required this.fromUser, required this.text, this.response, this.offline = false, this.source});
  final bool fromUser;

  /// User text, the AI reply, or — for [offline] entries — the id of an offline MChS-base topic.
  final String text;
  final Map<String, dynamic>? response;
  final bool offline;
  final ChatSource? source;
}

/// Which offline answer to give (no network / server unreachable): an [OfflineTopic] id.
String offlineIntent(String text) => offlineTopic(text).id;

class ChatNotifier extends Notifier<List<ChatEntry>> {
  bool busy = false;

  @override
  List<ChatEntry> build() => const [];

  /// The trip's route, else the route selected in Explore (null when none is chosen).
  TrekRoute? _contextRoute() {
    final routes = ref.read(routesProvider).value;
    final id = ref.read(tripProvider)?.routeId ?? ref.read(settingsProvider).selectedRouteId;
    return id == null ? null : routes?.byId(id);
  }

  /// Online: `/api/assistant/chat` (Gemini as a mountain guide / MChS rescuer, with the selected route).
  /// Offline, or when the server cannot be reached: the built-in offline MChS base.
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
      final route = _contextRoute();
      final res = await ref.read(apiClientProvider).assistantChat(
            message: msg,
            lang: lang,
            routeContext: route?.name(lang),
            routeId: route?.id,
            profile: ref.read(profileProvider)?.toAiProfile(),
            history: history,
          );
      final reply = '${res['reply'] ?? ''}'.trim();
      if (reply.isEmpty) throw ApiException('empty reply');
      final source = res['engine'] == 'gemini' ? ChatSource.gemini : ChatSource.offlineBase;
      state = [...state, ChatEntry(fromUser: false, text: reply, response: res, source: source)];
    } on ApiException catch (_) {
      state = [...state, ChatEntry(fromUser: false, text: offlineIntent(msg), offline: true, source: ChatSource.offlineBase)];
    } finally {
      busy = false;
    }
  }

  void clear() => state = const [];
}

final chatProvider = NotifierProvider<ChatNotifier, List<ChatEntry>>(ChatNotifier.new);
