import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../managers/native_dashboards/dashboard_model.dart';
import '../../managers/native_dashboards/entity_store.dart';
import '../../managers/native_dashboards/floor_plan.dart';
import '../mdi_icon.dart';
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
          final look = switch (floorLookOf(card.config['look'])) {
            'auto' => scope.theme.dark ? 'blue' : 'white',
            final l => l,
          };
          return _FloorPlanView(
            floors: floors,
            marks: marks,
            auto: at,
            look: look,
            scope: scope,
            title: switch (card.config['title']) {
              final String t => t,
              _ => null,
            },
            zoom: switch (card.config['zoom']) {
              final num z => z.toDouble().clamp(1.0, 4.0),
              _ => 1.0,
            },
            markerSize: switch (card.config['marker_size']) {
              final num s => s.toDouble().clamp(16.0, 96.0),
              _ => 28.0,
            },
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
      // A picture of its own, such as the pet's photo on its person.
      picture: switch (row['picture']) {
        final String p when p.trim().isNotEmpty => p.trim(),
        _ => null,
      },
    );
  }
}

class _FloorPlanView extends StatefulWidget {
  const _FloorPlanView({
    required this.floors,
    required this.marks,
    required this.auto,
    required this.look,
    required this.scope,
    required this.title,
    this.zoom = 1,
    this.markerSize = 28,
  });

  final List<FloorPlanFloor> floors;

  /// How far the plan is magnified around the first tracked entity, 1 for
  /// the whole floor.
  final double zoom;

  /// The dots' width in logical pixels.
  final double markerSize;

  /// The marks on each floor, by floor.
  final List<List<FloorMark>> marks;

  /// The floor the entities are on.
  final int auto;

  /// `white` or `blue`.
  final String look;
  final CardScope scope;
  final String? title;

  @override
  State<_FloorPlanView> createState() => _FloorPlanViewState();
}

class _FloorPlanViewState extends State<_FloorPlanView> {
  /// A floor picked by a tap on the floor name, kept until the entities
  /// move to another floor.
  int? _picked;

  FloorPlanFloor get floor => widget.floors[at];
  int get at => (_picked ?? widget.auto).clamp(0, widget.floors.length - 1);
  List<FloorMark> get marks => widget.marks[at];
  String get _src => floor.imageFor(widget.look);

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
    if (old.auto != widget.auto) _picked = null;
    _resolve();
  }

  Future<void> _resolve() async {
    final src = _src.trim();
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
              widget.floors.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (widget.title != null && widget.title!.trim().isNotEmpty)
                    Flexible(
                      child: Text(
                        widget.title!,
                        style: TextStyle(color: t.muted, fontSize: 13),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  // More than one floor: the floor shown, and a tap on it
                  // shows the next.
                  if (widget.floors.length > 1)
                    InkWell(
                      onTap: () => setState(
                        () => _picked = (at + 1) % widget.floors.length,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            MdiIcon(
                              name: 'mdi:layers-outline',
                              size: 16,
                              color: t.muted,
                              fallback: Icons.layers_outlined,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              floor.name.isEmpty ? '${at + 1}' : floor.name,
                              style: TextStyle(color: t.muted, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: aspect,
                child: LayoutBuilder(
                  builder: (context, box) {
                    final size = box.biggest;
                    final z = widget.zoom;
                    // The plan moved and magnified so the first dot is as
                    // near the middle as the picture's edges allow.
                    final focus = [
                      for (final m in marks) ?(m.at ?? m.room?.center),
                    ].firstOrNull;
                    final shift = z <= 1 || focus == null
                        ? Offset.zero
                        : Offset(
                            (size.width / 2 - focus.dx * size.width * z).clamp(
                              size.width - size.width * z,
                              0,
                            ),
                            (size.height / 2 - focus.dy * size.height * z)
                                .clamp(size.height - size.height * z, 0),
                          );
                    final scale = focus == null ? 1.0 : z;
                    return ClipRect(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: Transform.translate(
                              offset: shift,
                              child: Transform.scale(
                                scale: scale,
                                alignment: Alignment.topLeft,
                                child: _plan(provider),
                              ),
                            ),
                          ),
                          for (final m in marks)
                            if (m.at ?? m.room?.center case final p?)
                              _Dot(
                                mark: m,
                                at: p,
                                box: size * scale,
                                shift: shift,
                                size: widget.markerSize,
                                scope: widget.scope,
                              ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The floor's picture with its rooms drawn over it.
  Widget _plan(ImageProvider provider) {
    final t = widget.scope.theme;
    return Stack(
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
              rooms: floor.rooms,
              lit: {
                for (final m in marks)
                  if (m.room != null) m.room!.key,
              },
              color: t.primary,
              outline: t.muted,
            ),
          ),
        ),
      ],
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
    this.shift = Offset.zero,
    this.size = 28,
  });

  final FloorMark mark;
  final Offset at;
  final Size box;
  final CardScope scope;

  /// Where the plan's top left corner stands, when it is magnified.
  final Offset shift;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = scope.theme;
    final picture = scope.manager.haImage(mark.picture);
    return Positioned(
      left: shift.dx + at.dx * box.width - size / 2,
      top: shift.dy + at.dy * box.height - size / 2,
      width: size,
      height: size,
      child: Semantics(
        label: mark.label,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: t.primary,
            border: Border.all(color: Colors.white, width: size > 40 ? 3 : 2),
            boxShadow: const [
              BoxShadow(blurRadius: 4, color: Color(0x66000000)),
            ],
          ),
          child: ClipOval(
            child: picture == null
                ? Center(
                    child: Text(
                      mark.initial,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: size / 2,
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
