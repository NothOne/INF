import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../core/motion.dart';
import '../../core/prefs.dart';
import '../../core/relation_store.dart';
import '../../core/widgets/avatar.dart';
import 'settings_widgets.dart';

class SettingsPrivacyPage extends StatelessWidget {
  const SettingsPrivacyPage({super.key});

  void _showBlocked(BuildContext context) {
    showActionSheet<void>(
      context: context,
      isScrollControlled: true,
      // Solid in every style: tall scrollable list over a frosted sheet hurts scroll frame rate.
      frosted: false,
      builder: (sheetContext) => AnimatedBuilder(
        animation: Prefs.instance.blockedNotifier,
        builder: (sheetContext, _) {
          final users = Prefs.instance.blockedUsers;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ListTile(title: Text('已屏蔽的用户', style: TextStyle(fontWeight: FontWeight.w700))),
                  if (users.isEmpty)
                    const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 28), child: Text('没有屏蔽任何人'))
                  else
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final user in users)
                            ListTile(
                              leading: Avatar(url: user.avatarUrl, size: 36),
                              title: Text(user.screenName.isEmpty ? user.id : user.screenName),
                              trailing: TextButton(
                                onPressed: () => RelationStore.instance.setBlocked(user, false),
                                child: const Text('解除'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([Prefs.instance, Prefs.instance.blockedNotifier]),
      builder: (context, _) {
        final prefs = Prefs.instance;
        return SettingsScaffold(
          title: '隐私与屏蔽',
          children: [
            const SettingsSectionTitle('浏览记录'),
            SwitchListTile(
              value: prefs.recordHistory,
              onChanged: (enabled) {
                (enabled ? Haptic.toggleOn : Haptic.toggleOff).play();
                prefs.setRecordHistory(enabled);
              },
              title: const Text('记录浏览历史'),
              subtitle: const Text('关掉后不再记录新打开过的微博；已记录的不受影响'),
            ),
            const Divider(),
            const SettingsSectionTitle('本机屏蔽'),
            ListTile(
              title: const Text('已屏蔽的用户'),
              subtitle: Text(
                prefs.blockedUsers.isEmpty
                    ? '长按微博可屏蔽此人；只保存在本机'
                    : '${prefs.blockedUsers.length} 人，列表中不显示 TA 们的微博',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _showBlocked(context),
            ),
          ],
        );
      },
    );
  }
}
