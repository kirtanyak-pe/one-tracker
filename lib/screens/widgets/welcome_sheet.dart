import 'package:flutter/widgets.dart';
import 'package:onyx/onyx.dart';

import '../../app_controller.dart';
import '../../ui/access_disclosure.dart';
import '../../ui/motion.dart';

/// First run, in two steps: everything stays on this phone, then the access
/// it can use. Only SMS is needed; the rest makes detection better. Each row
/// says what it reads, so Allow goes straight to Android.
Future<void> showWelcomeSheet(BuildContext context) async {
  final app = AppScope.of(context);
  await showOSheet<void>(context, builder: (_) => const _WelcomeSheet());
  await app.markWelcomed();
}

class _WelcomeSheet extends StatefulWidget {
  const _WelcomeSheet();

  @override
  State<_WelcomeSheet> createState() => _WelcomeSheetState();
}

class _WelcomeSheetState extends State<_WelcomeSheet> {
  bool _access = false;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: Motion.of(context, Motion.medium),
    curve: Motion.enter,
    alignment: Alignment.topCenter,
    child: AnimatedSwitcher(
      duration: Motion.of(context, Motion.medium),
      switchInCurve: Motion.enter,
      switchOutCurve: Motion.enter,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(a),
          child: child,
        ),
      ),
      child: _access
          ? const _AccessStep(key: ValueKey('access'))
          : _PrivacyStep(key: const ValueKey('privacy'), onContinue: () => setState(() => _access = true)),
    ),
  );
}

/// Step 1: one promise, one picture, one button.
class _PrivacyStep extends StatelessWidget {
  const _PrivacyStep({super.key, required this.onContinue});

  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final t = context.colors;
    final text = context.type;

    Widget fact(IconData icon, String label) => Expanded(
      child: Column(
        children: [
          Icon(icon, size: 22, color: t.ink),
          const SizedBox(height: OSpace.sm),
          Text(label, textAlign: TextAlign.center, style: text.smallStrong),
        ],
      ),
    );

    return OSheetBody(
      scroll: false,
      actions: [OButton(label: 'Continue', size: OButtonSize.lg, expand: true, onPressed: onContinue)],
      child: Column(
        children: [
          const SizedBox(height: OSpace.lg),
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(color: t.accentSoft, shape: BoxShape.circle),
            child: Icon(LucideIcons.shieldCheck, size: 48, color: t.accent),
          ),
          const SizedBox(height: OSpace.xl),
          Text('Everything stays on your phone', textAlign: TextAlign.center, style: text.title2),
          const SizedBox(height: OSpace.sm),
          Text(
            'Your payments are read and kept right here. Nothing is ever uploaded.',
            textAlign: TextAlign.center,
            style: text.body.copyWith(color: t.inkSoft),
          ),
          const SizedBox(height: OSpace.xxl),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              fact(LucideIcons.wifiOff, 'No internet'),
              fact(LucideIcons.userX, 'No sign-up'),
              fact(LucideIcons.receiptText, 'Only payments'),
            ],
          ),
          const SizedBox(height: OSpace.md),
        ],
      ),
    );
  }
}

/// Step 2: what it can read. SMS is the one it needs.
class _AccessStep extends StatelessWidget {
  const _AccessStep({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = context.colors;

    Widget done() => Padding(
      padding: const EdgeInsets.all(OSpace.sm),
      child: Icon(LucideIcons.circleCheck, color: t.positive),
    );

    Widget row(IconData icon, String title, String body, {required bool granted, Widget? trailing}) =>
        ORow(leading: Icon(icon), title: Text(title), subtitle: Text(body), trailing: granted ? done() : trailing);

    // Every Allow shows the full disclosure first (Google Play), then Android's prompt.
    Widget allow(Access access) =>
        OButton.secondary(label: 'Allow', size: OButtonSize.sm, onPressed: () => askAccess(context, access));

    return OSheetBody(
      title: 'Choose what it reads',
      subtitle: 'Only bank SMS is needed. The others help it catch and sort more payments.',
      actions: [
        if (app.smsGranted)
          OButton(label: 'Start tracking', size: OButtonSize.lg, expand: true, onPressed: () => Navigator.pop(context))
        else ...[
          OButton(
            label: app.smsBlocked ? 'Turn on SMS in Settings' : 'Allow SMS',
            size: OButtonSize.lg,
            expand: true,
            onPressed: () => askAccess(context, Access.sms),
          ),
          OButton.ghost(label: 'Not now', size: OButtonSize.lg, expand: true, onPressed: () => Navigator.pop(context)),
        ],
      ],
      child: OGroup(
        children: [
          row(
            LucideIcons.messageSquareText,
            'Bank SMS',
            'Bank, card and UPI alerts, the last 90 days and new ones',
            granted: app.smsGranted,
            trailing: const OBadge(label: 'Needed'),
          ),
          row(
            LucideIcons.bellRing,
            'Payment notifications',
            'Optional. Catches UPI payments that send no SMS',
            granted: app.notificationsGranted,
            trailing: allow(Access.notifications),
          ),
          row(
            LucideIcons.contactRound,
            'Contact photos',
            'Optional. Faces on payments to people you know',
            granted: app.contactsGranted,
            trailing: allow(Access.contacts),
          ),
        ],
      ),
    );
  }
}
