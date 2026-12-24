import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

enum SuiteArea {
  crm('CRM', Icons.contact_page_outlined),
  hr('HRMS', Icons.groups_outlined),
  sales('Sales & POS', Icons.shopping_bag_outlined),
  stock('Inventory', Icons.inventory_2_outlined),
  finance('Finance', Icons.account_balance_outlined),
  projects('Projects', Icons.view_kanban_outlined),
  business('Business Suite', Icons.grid_view_rounded);

  const SuiteArea(this.label, this.icon);
  final String label;
  final IconData icon;
}

const menuCorners = BorderRadius.all(Radius.circular(14));

class MenuChevron extends StatelessWidget {
  const MenuChevron({super.key});
  @override
  Widget build(BuildContext context) =>
      const Icon(Icons.keyboard_arrow_down_rounded, size: 22);
}

AppBar workspaceBar(
  SuiteArea area, {
  required Widget title,
  List<Widget>? actions,
  Widget? leading,
  PreferredSizeWidget? bottom,
}) => AppBar(
  leading: leading,
  actions: actions,
  bottom: bottom,
  titleSpacing: 6,
  toolbarHeight: kToolbarHeight,
  flexibleSpace: Builder(
    builder: (context) {
      final palette = Theme.of(context).colorScheme;
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [palette.secondaryContainer, palette.surface],
            stops: const [0, .85],
          ),
        ),
        child: const SizedBox.expand(),
      );
    },
  ),
  title: Builder(
    builder: (context) {
      final accent = Theme.of(context).colorScheme.primary;
      return TweenAnimationBuilder<double>(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        tween: Tween(begin: 0.0, end: 1.0),
        builder: (_, progress, child) => Transform.translate(
          offset: Offset(0, 5 * (1 - progress)),
          child: child,
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: leading == null && !(ModalRoute.of(context)?.canPop ?? false)
                ? 10
                : 0,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (MediaQuery.textScalerOf(context).scale(19) < 27)
                Row(
                  children: [
                    Icon(area.icon, size: 14, color: accent),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        area.label.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: accent,
                          fontWeight: FontWeight.w800,
                          fontSize: 10,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 2),
              DefaultTextStyle.merge(
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: title,
              ),
            ],
          ),
        ),
      );
    },
  ),
);

/// Keep the record identity visible even when only a cached name is available.
class RecordHeading extends StatelessWidget {
  const RecordHeading(this.name, this.icon, {super.key});
  final String name;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = theme.colorScheme;
    return Semantics(
      header: true,
      child: Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Icon(icon, color: palette.primary, size: 22),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(name, style: theme.textTheme.titleLarge)),
            ],
          ),
        ),
      ),
    );
  }
}

class SuiteNotice extends StatelessWidget {
  const SuiteNotice(
    this.message, {
    super.key,
    this.icon = Icons.inbox_outlined,
    this.hint,
    this.action,
  });
  final String message;
  final IconData icon;
  final String? hint;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: palette.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(9),
                child: Icon(icon, color: palette.primary, size: 20),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    message,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (hint != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      hint!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: palette.onSurfaceVariant,
                      ),
                    ),
                  ],
                  ?action,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class StatusLabel extends StatelessWidget {
  const StatusLabel(this.value, {super.key});
  final String value;
  @override
  Widget build(BuildContext context) {
    final color = switch (value.trim().toLowerCase()) {
      'approved' ||
      'completed' ||
      'paid' ||
      'won' ||
      'active' ||
      'confirmed' => const Color(0xff006744),
      'pending' ||
      'in progress' ||
      'submitted' ||
      'open' => const Color(0xff914200),
      'cancelled' ||
      'rejected' ||
      'lost' ||
      'overdue' => const Color(0xffae2343),
      _ => const Color(0xff4f5272),
    };
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: Color.lerp(Colors.white, color, .095),
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 9),
      child: Text(
        value,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class RecordField extends StatelessWidget {
  const RecordField(
    this.label,
    this.value, {
    super.key,
    this.selectable = false,
  });
  final String label;
  final String value;
  final bool selectable;
  @override
  Widget build(BuildContext context) {
    final copyable = const {
      'phone',
      'mobile',
      'email',
      'email address',
      'work email',
      'website',
      'address',
    }.contains(label.toLowerCase());
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 2),
      child: ListTile(
        dense: true,
        title: Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Align(
            alignment: Alignment.centerLeft,
            child: label == 'Status'
                ? StatusLabel(value)
                : selectable
                ? SelectableText(value, style: theme.textTheme.titleMedium)
                : Text(value, style: theme.textTheme.titleMedium),
          ),
        ),
        trailing: copyable
            ? IconButton(
                tooltip: 'Copy $label',
                icon: const Icon(Icons.copy_rounded, size: 19),
                onPressed: () async {
                  try {
                    await Clipboard.setData(ClipboardData(text: value));
                  } on PlatformException {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Could not copy this value.'),
                      ),
                    );
                    return;
                  }
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('$label copied'),
                      duration: const Duration(seconds: 1),
                    ),
                  );
                },
              )
            : null,
      ),
    );
  }
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, this.icon, {super.key});
  final String text;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Row(
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    ),
  );
}
