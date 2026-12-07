import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../managers/native_dashboards/dashboard_model.dart';
import '../../managers/native_dashboards/entity_store.dart';
import '../../managers/native_dashboards/floor_plan.dart';
import 'card_picture.dart';
import 'dashboard_cards.dart';

/// The folder uploaded floor plans are kept in, and the prefix a card's
/// `image` uses for one (`ks-image:plan.png`).
const floorPlanImagePrefix = 'ks-image:';
const dashboardImagesFolder = 'dashboard_images';

/// A house plan with its rooms drawn over it: each tracked entity's room is
/// highlighted, and its dot stands where it reports an x and y. The rooms
/// are the card's `rooms`, area id or name to a polygon in 0 to 1 image
/// coordinates; see [parseFloorRooms].
class FloorPlanCard extends StatelessWidget {
  const FloorPlanCard({super.key, required this.card, required this.scope});

  final DashboardCard card;
  final CardScope scope;

  @override
  Widget build(BuildContext context) {
    final floors = parseFloors(card.config);
    final rows = card.entityRows;
    final watched = [
      for (final r in rows) scope.manager.entities.watch(r['entity'] as String),
    ];
    return CardShell(
      scope: scope,
      child: ListenableBuilder(
        listenable: Listenable.merge(watched),
        builder: (context, _) {
          List<FloorMark> marksOn(FloorPlanFloor f) => [
            for (final r in rows)
              _markOf(
                r,
                f.rooms,
                scope.manager.entities.watch(r['entity'] as String).value,
              ),
          ];
          final marks = [for (final f in floors) marksOn(f)];
          final at = floorToShow(marks);
          return _FloorPlanView(
            floor: floors[at],
            marks: marks[at],
            scope: scope,
            title: switch (card.config['title']) {
              final String t => t,
              _ => null,
            },
            floorLabel: floors.length > 1 ? floors[at].name : '',
          );
        },
      ),
    );
  }

  FloorMark _markOf(
    Map<String, Object?> row,
    List<FloorRoom> rooms,
    EntityState? s,
  ) {
    final id = row['entity'] as String;
    final attribute = '${row['attribute'] ?? card.config['attribute'] ?? ''}';
    final attributes = s?.attributes ?? const <String, Object?>{};
    final name = '${row['name'] ?? attributes['friendly_name'] ?? id}';
    return floorMark(
      entity: id,
      label: name,
      rooms: rooms,
      value: attribute.isEmpty ? s?.state : attributes[attribute],
      attributes: attributes,
      xKey: '${row['x_attribute'] ?? card.config['x_attribute'] ?? 'x'}',
      yKey: '${row['y_attribute'] ?? card.config['y_attribute'] ?? 'y'}',
    );
  }
}

class _FloorPlanView extends StatefulWidget {
  const _FloorPlanView({
    required this.floor,
    required this.marks,
    required this.scope,
    required this.title,
    required this.floorLabel,
  });

  final FloorPlanFloor floor;
  final List<FloorMark> marks;
  final CardScope scope;
  final String? title;
  final String floorLabel;

  @override
  State<_FloorPlanView> createState() => _FloorPlanViewState();
}

class _FloorPlanViewState extends State<_FloorPlanView> {
  ImageProvider? _provider;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  double? _aspect;
  String _for = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_FloorPlanView old) {
    super.didUpdateWidget(old);
    _resolve();
  }

  Future<void> _resolve() async {
    final src = widget.floor.image.trim();
    if (src == _for) return;
    _for = src;
    _unlisten();
    _aspect = null;
    ImageProvider? provider;
    if (src.startsWith(floorPlanImagePrefix)) {
      final docs = await getApplicationDocumentsDirectory();
      // One file name, never a path: a card cannot reach outside the folder.
      final name = src.substring(floorPlanImagePrefix.length).split('/').last;
      provider = name.isEmpty || name.startsWith('.')
          ? null
          : FileImage(File('${docs.path}/$dashboardImagesFolder/$name'));
    } else if (widget.scope.manager.haImage(src) case final at?) {
      provider = NetworkImage(at.uri.toString(), headers: at.headers);
    }
    if (!mounted || _for != src) return;
    setState(() => _provider = provider);
    if (provider == null) return;
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener((info, _) {
      final aspect = info.image.width / info.image.height;
      // Only its size is wanted; a GIF keeps sending frames.
      info.dispose();
      if (!mounted) return;
      setState(() => _aspect = aspect);
    }, onError: (_, _) {});
    stream.addListener(listener);
    _stream = stream;
    _listener = listener;
  }

  void _unlisten() {
    if (_listener != null) _stream?.removeListener(_listener!);
    _stream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _unlisten();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.scope.theme;
    final provider = _provider;
    if (provider == null) {
      return Center(child: Icon(Icons.map_outlined, size: 40, color: t.muted));
    }
    final aspect = _aspect ?? 1.5;
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          if (widget.title != null && widget.title!.trim().isNotEmpty ||
              widget.floorLabel.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                [
                  widget.title ?? '',
                  widget.floorLabel,
                ].where((s) => s.trim().isNotEmpty).join(' · '),
                style: TextStyle(color: t.muted, fontSize: 13),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: aspect,
                child: LayoutBuilder(
                  builder: (context, box) => Stack(
                    children: [
                      Positioned.fill(
                        child: Image(
                          image: provider,
                          fit: BoxFit.fill,
                          errorBuilder: (_, _, _) => Center(
                            child: Icon(
                              Icons.broken_image_outlined,
                              size: 40,
                              color: t.muted,
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: CustomPaint(
                          painter: FloorRoomsPainter(
                            rooms: widget.floor.rooms,
                            lit: {
                              for (final m in widget.marks)
                                if (m.room != null) m.room!.key,
                            },
                            color: t.primary,
                            outline: t.muted,
                          ),
                        ),
                      ),
                      for (final m in widget.marks)
                        if (m.at ?? m.room?.center case final p?)
                          _Dot(
                            mark: m,
                            at: p,
                            box: box.biggest,
                            scope: widget.scope,
                          ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The rooms' outlines, and the rooms in [lit] filled.
class FloorRoomsPainter extends CustomPainter {
  FloorRoomsPainter({
    required this.rooms,
    required this.lit,
    required this.color,
    required this.outline,
  });

  final List<FloorRoom> rooms;
  final Set<String> lit;
  final Color color;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    for (final room in rooms) {
      final path = Path()
        ..addPolygon([
          for (final p in room.points) p.scale(size.width, size.height),
        ], true);
      if (lit.contains(room.key)) {
        canvas.drawPath(path, Paint()..color = color.withValues(alpha: .4));
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = color,
        );
      } else {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = outline.withValues(alpha: .35),
        );
      }
    }
  }

  @override
  bool shouldRepaint(FloorRoomsPainter old) =>
      old.rooms != rooms ||
      old.color != color ||
      old.lit.length != lit.length ||
      !old.lit.containsAll(lit);
}

/// An entity's dot: its picture, or its initial.
class _Dot extends StatelessWidget {
  const _Dot({
    required this.mark,
    required this.at,
    required this.box,
    required this.scope,
  });

  final FloorMark mark;
  final Offset at;
  final Size box;
  final CardScope scope;

  static const _size = 28.0;

  @override
  Widget build(BuildContext context) {
    final t = scope.theme;
    final picture = scope.manager.haImage(mark.picture);
    return Positioned(
      left: at.dx * box.width - _size / 2,
      top: at.dy * box.height - _size / 2,
      width: _size,
      height: _size,
      child: Semantics(
        label: mark.label,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: t.primary,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: const [
              BoxShadow(blurRadius: 4, color: Color(0x66000000)),
            ],
          ),
          child: ClipOval(
            child: picture == null
                ? Center(
                    child: Text(
                      mark.initial,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                  )
                : CardPicture(
                    url: picture.uri.toString(),
                    headers: picture.headers,
                    errorBuilder: (_, _, _) => Center(
                      child: Text(
                        mark.initial,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
