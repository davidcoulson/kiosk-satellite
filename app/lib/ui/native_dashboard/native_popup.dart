import 'package:flutter/material.dart';

import '../../l10n/messages.dart';
import '../../managers/native_dashboards/voice_popup.dart';
import '../../managers/native_dashboards/native_dashboard_manager.dart';
import '../build_failure.dart';
import 'dashboard_cards.dart';
import 'dashboard_layout.dart';
import 'dashboard_theme.dart';
import 'holder_cards.dart';
import 'more_info.dart';

/// The answer popup in [NativeDashboardManager.popup], over whatever is on
/// screen: a few cards in the more info dialog's frame, closed by a tap
/// outside, its close button, its timeout or the end of the voice session.
class AnswerPopupLayer extends StatelessWidget {
  const AnswerPopupLayer({super.key, required this.manager});

  final NativeDashboardManager manager;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<DashboardPopup?>(
    valueListenable: manager.popup,
    builder: (context, popup, _) => popup == null
        ? const SizedBox.shrink()
        : SizedBox.expand(
            // A popup that could not be drawn says so and closes on a tap.
            child: BuildFailureScope(
              note: l10n(context).nativeDashboardPopupFailed,
              onTap: manager.closePopup,
              child: _PopupDialog(
                key: ValueKey(popup.id),
                manager: manager,
                popup: popup,
              ),
            ),
          ),
  );
}

/// The share of the screen's width a popup takes, by its size and where it
/// stands: a corner popup sits beside the dashboard, so it stays narrow.
double popupWidthFactor(String size, [String position = 'center']) =>
    position == 'center'
    ? switch (size) {
        'small' => .34,
        'large' => .5,
        _ => .42,
      }
    : size == 'small'
    ? .3
    : .35;

/// Where a popup at [position] stands on the screen.
Alignment popupAlignment(String position) => switch (position) {
  'top_right' => Alignment.topRight,
  'bottom_right' => Alignment.bottomRight,
  _ => Alignment.center,
};

class _PopupDialog extends StatelessWidget {
  const _PopupDialog({super.key, required this.manager, required this.popup});

  final NativeDashboardManager manager;
  final DashboardPopup popup;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final m = manager;
    final metrics = DashboardMetrics.of(
      screenClassOf(size),
    ).withTextScale(m.textScale.value);
    final t = DashboardTheme.of(context, id: m.themeId.value);
    final radius = t.cardRadius;
    final scope = CardScope(
      m,
      t,
      radius == null ? metrics : metrics.withRadius(radius),
    );
    return NativeDialogFrame(
      manager: m,
      onClose: m.closePopup,
      width: (size.width * popupWidthFactor(popup.size, popup.position)).clamp(
        360.0,
        900.0,
      ),
      alignment: popupAlignment(popup.position),
      heightFactor: popup.size == 'large' ? 1 : .85,
      // Cards, not text: the same margin all round.
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, box) => ListenableBuilder(
          // A Markdown card's text is measured once drawn; the cards lay
          // out again around it.
          listenable: Listenable.merge([
            measuredCardHeights,
            m.words,
            m.precisions,
          ]),
          builder: (context, _) {
            final packed = packCards(popup.cards, box.maxWidth, scope.metrics);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (popup.title != null)
                  Padding(
                    // Room for the close button at the corner.
                    padding: const EdgeInsets.only(right: 40, bottom: 12),
                    child: Text(
                      popup.title!,
                      style: TextStyle(
                        color: t.text,
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                SizedBox(
                  width: box.maxWidth,
                  height: packed.height,
                  // The dots of a Swipe card may stand in the heading above it.
                  child: PageDotsHost(
                    child: Stack(
                      children: [
                        for (final p in packed.cards)
                          Positioned.fromRect(
                            rect: p.rect,
                            child: DashboardCardView(
                              card: p.drawn,
                              scope: scope,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
