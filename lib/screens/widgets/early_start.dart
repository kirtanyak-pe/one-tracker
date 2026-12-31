import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import 'package:onyx/onyx.dart';

import '../../app_controller.dart';
import '../../ui/format.dart';

String _payments(int n) => n == 1 ? '1 transaction' : '$n transactions';

/// "Started 28 Dec" under the month on Home, when it began before the 1st.
/// Opens [showEarlyStartSheet].
class EarlyStartLine extends StatelessWidget {
  const EarlyStartLine({super.key, required this.start});

  final DateTime start;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = context.colors;
    final left = app.leftBehind(app.month.month).length;
    final label = [
      'Started ${DateFormat('d MMM').format(start)}',
      if (left > 0) '$left still in ${monthName(start)}',
    ].join(', ');
    return OPressable(
      onTap: () => showEarlyStartSheet(context),
      semanticLabel: label,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: OSpace.md, vertical: OSpace.md),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text(label, style: context.type.small.tabular)),
            const SizedBox(width: OSpace.xs),
            Icon(LucideIcons.chevronRight, size: 16, color: t.inkSoft),
          ],
        ),
      ),
    );
  }
}

/// Why the month on screen has already started, with the ways to add what was
/// missed or undo it.
Future<void> showEarlyStartSheet(BuildContext context) =>
    showOSheet<void>(context, builder: (_) => const _EarlyStartSheet());

class _EarlyStartSheet extends StatelessWidget {
  const _EarlyStartSheet();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final month = app.month.month;
    final start = app.startedEarly;
    if (start == null) return const SizedBox.shrink(); // moved back while open
    final next = monthName(month), before = monthName(start);
    final moved = [for (final e in app.movedIntoMonth) e.txn.id];
    final left = [for (final e in app.leftBehind(month)) e.txn.id];

    // The sheet's own context is gone after pop; toast from the root navigator.
    Future<void> run(Future<void> Function() change, String done, Future<void> Function() undo) async {
      final root = Navigator.of(context, rootNavigator: true).context;
      Navigator.pop(context);
      await change();
      if (root.mounted) OToast.show(root, done, actionLabel: 'Undo', onAction: undo);
    }

    return OSheetBody(
      title: '$next started on ${DateFormat('d MMMM').format(start)}',
      subtitle: [
        'You counted a payment from that day in $next, so new payments count there too.',
        if (left.isNotEmpty)
          '${_payments(left.length)} made since then ${left.length == 1 ? 'is' : 'are'} still in $before.',
      ].join(' '),
      actions: [
        if (left.isNotEmpty)
          OButton(
            label: 'Move ${left.length == 1 ? 'it' : 'them'} to $next',
            size: OButtonSize.lg,
            expand: true,
            onPressed: () => run(
              () => app.moveManyToNextMonth(left),
              '${_payments(left.length)} counted in $next',
              () => app.moveManyBack(left),
            ),
          )
        else
          OButton(label: 'Done', size: OButtonSize.lg, expand: true, onPressed: () => Navigator.pop(context)),
        OButton.ghost(
          label: 'Move all back to $before',
          size: OButtonSize.lg,
          expand: true,
          onPressed: () => run(
            () => app.moveManyBack(moved),
            '${_payments(moved.length)} back in $before',
            () => app.moveManyToNextMonth(moved),
          ),
        ),
      ],
      child: const SizedBox.shrink(),
    );
  }
}
