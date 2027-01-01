import 'package:material_ui/material_ui.dart';

import 'agent_chat_view.dart';

/// The built-in assistant chat tab.
class AgentPage extends StatelessWidget {
  const AgentPage({
    super.key,
    required this.tabId,
    required this.autofocus,
    required this.onTitleChanged,
    required this.onWorkingChanged,
    this.historyAsSheet = false,
    this.serverId,
    this.vmid,
    this.paused = false,
    this.confirmVmOnOpen = false,
    this.onKeepCurrent,
  });

  final String tabId;
  final bool autofocus;
  final ValueChanged<String> onTitleChanged;
  final ValueChanged<bool> onWorkingChanged;

  /// When true, conversation history opens as a modal bottom sheet instead of
  /// a nested sidebar (used when embedded inside the workspace sidebar).
  final bool historyAsSheet;
  final int? serverId;
  final int? vmid;
  final bool paused;
  final bool confirmVmOnOpen;
  final VoidCallback? onKeepCurrent;

  @override
  Widget build(BuildContext context) {
    return AgentChatView(
      tabId: tabId,
      autofocus: autofocus,
      onTitleChanged: onTitleChanged,
      onWorkingChanged: onWorkingChanged,
      historyAsSheet: historyAsSheet,
      serverId: serverId,
      vmid: vmid,
      paused: paused,
      confirmVmOnOpen: confirmVmOnOpen,
      onKeepCurrent: onKeepCurrent,
    );
  }
}
