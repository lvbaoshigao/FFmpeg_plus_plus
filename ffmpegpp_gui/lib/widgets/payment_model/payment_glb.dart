import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Bounded static glTF 2.0 subset loader for the bundled payment plaque.
/// Supports GLB v2, embedded BIN/images, triangle primitives, POSITION,
/// NORMAL, TEXCOORD_0, unsigned indices, node matrix/TRS and opaque materials.
/// External resources, sparse accessors, animation, skinning, morphs, material
/// extensions (except KHR_materials_unlit), and non-triangle modes are rejected.
class PaymentModel {
  PaymentModel._(
    this.primitives,
    this.materials,
    this._images,
    this.meshCount,
    this.vertexCount,
    this.triangleCount,
  );
  static const _cacheLimit = 6;
  final List<PaymentPrimitive> primitives;
  final List<PaymentMaterial> materials;
  final List<ui.Image> _images;
  final int meshCount;

  /// Counts in the source GLB before the model-specific frame split.
  final int vertexCount;
  final int triangleCount;
  final Map<_ProjectionKey, PaymentProjection> _cache = {};
  bool _disposed = false;
  int get textureCount => _images.length;
  int get cachedProjectionCount => _cache.length;
  bool get isDisposed => _disposed;

  /// Parse and decode a GLB once. Decode failures and malformed input throw.
  static Future<PaymentModel> load(ByteData source) async {
    final parsed = _GlbReader(source).parse();
    final decoded = <ui.Image>[];
    try {
      for (final bytes in parsed.images) {
        final codec = await ui.instantiateImageCodec(bytes);
        try {
          decoded.add((await codec.getNextFrame()).image);
        } finally {
          codec.dispose();
        }
      }
      final mats = parsed.materials
          .map(
            (m) => PaymentMaterial(
              name: m.name,
              baseColor: m.color,
              textureImage: m.image == null ? null : decoded[m.image!],
              tileModeS: m.tileS,
              tileModeT: m.tileT,
              unlit: m.unlit,
              doubleSided: m.doubleSided,
            ),
          )
          .toList(growable: false);
      return PaymentModel._(
        List.unmodifiable(_partitionPaymentFrame(parsed.primitives, mats)),
        List.unmodifiable(mats),
        List.unmodifiable(decoded),
        parsed.meshCount,
        parsed.vertexCount,
        parsed.triangleCount,
      );
    } catch (_) {
      for (final image in decoded) {
        image.dispose();
      }
      rethrow;
    }
  }

  /// CPU projection cached by viewport and camera. Cache is model-owned and
  /// cleared with decoded images by [dispose].
  PaymentProjection project({
    required double width,
    required double height,
    required double yaw,
    required double pitch,
    required double zoom,
  }) {
    if (_disposed ||
        ![width, height, yaw, pitch, zoom].every((x) => x.isFinite) ||
        width <= 0 ||
        height <= 0) {
      return PaymentProjection.empty;
    }
    final y = yaw % (math.pi * 2),
        p = pitch.clamp(-1.2, 1.2).toDouble(),
        z = zoom.clamp(.65, 2.0).toDouble();
    final key = _ProjectionKey(width, height, y, p, z);
    final old = _cache.remove(key);
    if (old != null) {
      _cache[key] = old;
      return old;
    }
    final result = _buildProjection(width, height, y, p, z);
    _cache[key] = result;
    if (_cache.length > _cacheLimit) _cache.remove(_cache.keys.first);
    return result;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cache.clear();
    for (final image in _images) {
      image.dispose();
    }
  }

  PaymentProjection _buildProjection(
    double width,
    double height,
    double yaw,
    double pitch,
    double zoom,
  ) {
    const camera = .42, focal = .30;
    final cy = math.cos(yaw),
        sy = math.sin(yaw),
        cp = math.cos(pitch),
        sp = math.sin(pitch);
    final projected = <_ProjectedPrimitive>[];
    var minX = double.infinity,
        maxX = double.negativeInfinity,
        minY = double.infinity,
        maxY = double.negativeInfinity;

    for (final primitive in primitives) {
      final n = primitive.positions.length ~/ 3,
          xs = Float64List(n),
          ys = Float64List(n),
          ds = Float64List(n),
          normals = Float32List(n * 3);
      for (var v = 0; v < n; v++) {
        final k = v * 3,
            x = primitive.positions[k],
            y = primitive.positions[k + 1],
            z = primitive.positions[k + 2];
        final rx = cy * x + sy * z,
            rz = -sy * x + cy * z,
            ry = cp * y - sp * rz,
            d = sp * y + cp * rz,
            persp = focal / math.max(camera - d, .08);
        xs[v] = rx * persp;
        ys[v] = -ry * persp;
        ds[v] = d;
        minX = math.min(minX, xs[v]);
        maxX = math.max(maxX, xs[v]);
        minY = math.min(minY, ys[v]);
        maxY = math.max(maxY, ys[v]);
        final nx = primitive.normals[k],
            ny = primitive.normals[k + 1],
            nz = primitive.normals[k + 2],
            nrx = cy * nx + sy * nz,
            nrz = -sy * nx + cy * nz;
        normals[k] = nrx;
        normals[k + 1] = cp * ny - sp * nrz;
        normals[k + 2] = sp * ny + cp * nrz;
      }
      projected.add(_ProjectedPrimitive(primitive, xs, ys, ds, normals));
    }
    if (!minX.isFinite) return PaymentProjection.empty;
    final rawW = math.max(maxX - minX, 1e-6),
        rawH = math.max(maxY - minY, 1e-6),
        scale = math.min(width * .82 / rawW, height * .84 / rawH) * zoom;
    final ox = width * .5 - (minX + maxX) * .5 * scale,
        oy = height * .5 - (minY + maxY) * .5 * scale;
    final visible = <_Triangle>[];
    for (final item in projected) {
      final primitive = item.primitive,
          material = materials[primitive.materialIndex];
      final cameraLocalZ = camera * math.cos(yaw) * math.cos(pitch);
      final panelSide = cameraLocalZ > .001715
          ? 1
          : cameraLocalZ < -.001715
          ? -1
          : 0;
      if (primitive.isPanel && primitive.panelSide != panelSide) continue;
      final phase = primitive.isPanel
          ? 1
          : panelSide == 0 || primitive.frameBand == null
          ? 0
          : (primitive.frameBand == panelSide ? 2 : 0);
      for (var t = 0; t < primitive.indices.length; t += 3) {
        final a = primitive.indices[t],
            b = primitive.indices[t + 1],
            c = primitive.indices[t + 2];
        final ax = item.xs[a] * scale + ox,
            ay = item.ys[a] * scale + oy,
            bx = item.xs[b] * scale + ox,
            by = item.ys[b] * scale + oy,
            cx = item.xs[c] * scale + ox,
            cy2 = item.ys[c] * scale + oy;
        final area = (bx - ax) * (cy2 - ay) - (by - ay) * (cx - ax);
        if (area.abs() < .01 || (!material.doubleSided && area >= 0)) continue;
        visible.add(
          _Triangle(
            item,
            a,
            b,
            c,
            (item.ds[a] + item.ds[b] + item.ds[c]) / 3,
            phase,
          ),
        );
      }
    }
    if (visible.isEmpty) return PaymentProjection.empty;
    visible.sort((a, b) {
      final byLayer = a.phase.compareTo(b.phase);
      return byLayer != 0 ? byLayer : a.depth.compareTo(b.depth);
    });
    final batches = <PaymentDrawBatch>[];
    _BatchBuilder? batch;
    var materialIndex = -1;
    for (final tri in visible) {
      final nextMaterial = tri.item.primitive.materialIndex;
      if (nextMaterial != materialIndex) {
        if (batch != null) batches.add(batch.build());
        materialIndex = nextMaterial;
        batch = _BatchBuilder(materials[nextMaterial]);
      }
      batch!.add(tri, scale, ox, oy);
    }
    if (batch != null) batches.add(batch.build());
    return PaymentProjection(List.unmodifiable(batches), visible.length, scale);
  }
}

class PaymentPrimitive {
  const PaymentPrimitive({
    required this.name,
    required this.positions,
    required this.normals,
    required this.texCoords,
    required this.indices,
    required this.materialIndex,
    this.isPanel = false,
    this.frameBand,
    this.panelSide,
  });
  final String name;
  final Float32List positions, normals, texCoords;
  final Uint32List indices;
  final int materialIndex;
  final bool isPanel;

  /// -1 below the back panel plane, 0 between the panel planes, +1 above front.
  final int? frameBand;
  final int? panelSide;
}

/// Split only the bundled silver frame once during decode. The printable faces
/// remain whole; crossing frame triangles are clipped in model-root space and
/// normals/UVs are interpolated at z = +/-1.715 mm.
List<PaymentPrimitive> _partitionPaymentFrame(
  List<PaymentPrimitive> source,
  List<PaymentMaterial> materials,
) {
  const printZ = 0.001715;
  final output = <PaymentPrimitive>[];
  for (final primitive in source) {
    final material = materials[primitive.materialIndex];
    final isPanel = material.textureImage != null;
    if (isPanel) {
      output.add(
        PaymentPrimitive(
          name: primitive.name,
          positions: primitive.positions,
          normals: primitive.normals,
          texCoords: primitive.texCoords,
          indices: primitive.indices,
          materialIndex: primitive.materialIndex,
          isPanel: true,
          panelSide: primitive.positions[2] >= 0 ? 1 : -1,
        ),
      );
      continue;
    }
    if (!primitive.name.toLowerCase().contains('frame')) {
      output.add(primitive);
      continue;
    }

    final bands = <int, _FrameBandBuilder>{
      -1: _FrameBandBuilder(primitive),
      0: _FrameBandBuilder(primitive),
      1: _FrameBandBuilder(primitive),
    };
    for (var i = 0; i < primitive.indices.length; i += 3) {
      final triangle = <_ClipVertex>[
        _ClipVertex.from(primitive, primitive.indices[i]),
        _ClipVertex.from(primitive, primitive.indices[i + 1]),
        _ClipVertex.from(primitive, primitive.indices[i + 2]),
      ];
      bands[-1]!.addPolygon(_clipZ(triangle, -printZ, -1), -1);
      final aboveBack = _clipZ(triangle, -printZ, 1);
      bands[0]!.addPolygon(_clipZ(aboveBack, printZ, -1), 0);
      bands[1]!.addPolygon(_clipZ(triangle, printZ, 1), 1);
    }
    for (final band in [-1, 0, 1]) {
      final builder = bands[band]!;
      if (builder.indices.isNotEmpty) output.add(builder.build(band));
    }
  }
  return output;
}

class _ClipVertex {
  const _ClipVertex(
    this.x,
    this.y,
    this.z,
    this.nx,
    this.ny,
    this.nz,
    this.u,
    this.v,
  );
  factory _ClipVertex.from(PaymentPrimitive primitive, int index) {
    final p = index * 3, uv = index * 2;
    return _ClipVertex(
      primitive.positions[p],
      primitive.positions[p + 1],
      primitive.positions[p + 2],
      primitive.normals[p],
      primitive.normals[p + 1],
      primitive.normals[p + 2],
      primitive.texCoords[uv],
      primitive.texCoords[uv + 1],
    );
  }
  final double x, y, z, nx, ny, nz, u, v;
}

List<_ClipVertex> _clipZ(List<_ClipVertex> polygon, double plane, int sign) {
  if (polygon.length < 3) return const [];
  final output = <_ClipVertex>[];
  var previous = polygon.last;
  var previousDistance = sign * (previous.z - plane);
  for (final current in polygon) {
    final currentDistance = sign * (current.z - plane);
    final previousInside = previousDistance >= 0;
    final currentInside = currentDistance >= 0;
    if (previousInside != currentInside) {
      final t = previousDistance / (previousDistance - currentDistance);
      output.add(_interpolateVertex(previous, current, t, plane));
    }
    if (currentInside) output.add(current);
    previous = current;
    previousDistance = currentDistance;
  }
  return output;
}

_ClipVertex _interpolateVertex(
  _ClipVertex a,
  _ClipVertex b,
  double t,
  double plane,
) {
  var nx = a.nx + (b.nx - a.nx) * t;
  var ny = a.ny + (b.ny - a.ny) * t;
  var nz = a.nz + (b.nz - a.nz) * t;
  final length = math.sqrt(nx * nx + ny * ny + nz * nz);
  if (length > 0) {
    nx /= length;
    ny /= length;
    nz /= length;
  }
  return _ClipVertex(
    a.x + (b.x - a.x) * t,
    a.y + (b.y - a.y) * t,
    plane,
    nx,
    ny,
    nz,
    a.u + (b.u - a.u) * t,
    a.v + (b.v - a.v) * t,
  );
}

class _FrameBandBuilder {
  _FrameBandBuilder(this.source);
  final PaymentPrimitive source;
  final positions = <double>[], normals = <double>[], texCoords = <double>[];
  final indices = <int>[];

  void addPolygon(List<_ClipVertex> input, int band) {
    final polygon = <_ClipVertex>[];
    for (final vertex in input) {
      if (polygon.isEmpty || !_samePoint(polygon.last, vertex)) {
        polygon.add(vertex);
      }
    }
    if (polygon.length > 2 && _samePoint(polygon.first, polygon.last)) {
      polygon.removeLast();
    }
    if (polygon.length < 3) return;
    for (var i = 1; i + 1 < polygon.length; i++) {
      final a = polygon[0], b = polygon[i], c = polygon[i + 1];
      final abx = b.x - a.x, aby = b.y - a.y, abz = b.z - a.z;
      final acx = c.x - a.x, acy = c.y - a.y, acz = c.z - a.z;
      final nx = aby * acz - abz * acy;
      final ny = abz * acx - abx * acz;
      final nz = abx * acy - aby * acx;
      if (nx * nx + ny * ny + nz * nz < 1e-24) continue;
      final base = positions.length ~/ 3;
      for (final v in [a, b, c]) {
        positions
          ..add(v.x)
          ..add(v.y)
          ..add(v.z);
        normals
          ..add(v.nx)
          ..add(v.ny)
          ..add(v.nz);
        texCoords
          ..add(v.u)
          ..add(v.v);
      }
      indices
        ..add(base)
        ..add(base + 1)
        ..add(base + 2);
    }
  }

  PaymentPrimitive build(int band) => PaymentPrimitive(
    name: source.name,
    positions: Float32List.fromList(positions),
    normals: Float32List.fromList(normals),
    texCoords: Float32List.fromList(texCoords),
    indices: Uint32List.fromList(indices),
    materialIndex: source.materialIndex,
    frameBand: band,
  );
}

bool _samePoint(_ClipVertex a, _ClipVertex b) =>
    (a.x - b.x).abs() < 1e-10 &&
    (a.y - b.y).abs() < 1e-10 &&
    (a.z - b.z).abs() < 1e-10;

class PaymentMaterial {
  const PaymentMaterial({
    required this.name,
    required this.baseColor,
    required this.textureImage,
    required this.tileModeS,
    required this.tileModeT,
    required this.unlit,
    required this.doubleSided,
  });
  final String name;
  final ui.Color baseColor;
  final ui.Image? textureImage;
  final ui.TileMode tileModeS, tileModeT;
  final bool unlit, doubleSided;
}

class PaymentProjection {
  const PaymentProjection(this.batches, this.visibleTriangleCount, this.scale);
  static const empty = PaymentProjection([], 0, 0);
  final List<PaymentDrawBatch> batches;
  final int visibleTriangleCount;
  final double scale;
}

class PaymentDrawBatch {
  const PaymentDrawBatch({
    required this.materialName,
    required this.texture,
    required this.tileModeS,
    required this.tileModeT,
    required this.positions,
    required this.textureCoordinates,
    required this.colors,
  });
  final String materialName;
  final ui.Image? texture;
  final ui.TileMode tileModeS, tileModeT;
  final Float32List positions;
  final Float32List? textureCoordinates;
  final Int32List colors;
}

class _ProjectedPrimitive {
  const _ProjectedPrimitive(
    this.primitive,
    this.xs,
    this.ys,
    this.ds,
    this.normals,
  );
  final PaymentPrimitive primitive;
  final Float64List xs, ys, ds;
  final Float32List normals;
}

class _Triangle {
  const _Triangle(this.item, this.a, this.b, this.c, this.depth, this.phase);
  final _ProjectedPrimitive item;
  final int a, b, c;
  final double depth;
  final int phase;
}

class _BatchBuilder {
  _BatchBuilder(this.material);
  final PaymentMaterial material;
  final pos = <double>[], uv = <double>[];
  final colors = <int>[];
  void add(_Triangle tri, double scale, double ox, double oy) {
    final p = tri.item.primitive;
    for (final v in [tri.a, tri.b, tri.c]) {
      pos
        ..add(tri.item.xs[v] * scale + ox)
        ..add(tri.item.ys[v] * scale + oy);
      final image = material.textureImage;
      if (image != null) {
        uv
          ..add(p.texCoords[v * 2].clamp(0.0, 1.0) * image.width)
          ..add(p.texCoords[v * 2 + 1].clamp(0.0, 1.0) * image.height);
      }
      colors.add(
        material.unlit
            ? material.baseColor.toARGB32()
            : _shade(material.baseColor, tri.item.normals, v),
      );
    }
  }

  PaymentDrawBatch build() => PaymentDrawBatch(
    materialName: material.name,
    texture: material.textureImage,
    tileModeS: material.tileModeS,
    tileModeT: material.tileModeT,
    positions: Float32List.fromList(pos),
    textureCoordinates: material.textureImage == null
        ? null
        : Float32List.fromList(uv),
    colors: Int32List.fromList(colors),
  );
}

int _shade(ui.Color color, Float32List n, int v) {
  final k = v * 3;
  var x = n[k], y = n[k + 1], z = n[k + 2];
  final len = math.sqrt(x * x + y * y + z * z);
  if (len > 0) {
    x /= len;
    y /= len;
    z /= len;
  }
  const lx = .38, ly = .72, lz = .58;
  final diffuse = math.max(0.0, x * lx + y * ly + z * lz),
      spec =
          math
              .pow(math.max(0.0, (x * lx + y * ly + z * (lz + 1)) / 1.65), 18)
              .toDouble() *
          .42,
      light = (.40 + diffuse * .48).clamp(0.0, 1.0);
  int ch(int c) => (c * light + 255 * spec).round().clamp(0, 255);
  return ui.Color.fromARGB(
    (color.a * 255).round().clamp(0, 255),
    ch((color.r * 255).round().clamp(0, 255)),
    ch((color.g * 255).round().clamp(0, 255)),
    ch((color.b * 255).round().clamp(0, 255)),
  ).toARGB32();
}

class _ProjectionKey {
  const _ProjectionKey(this.w, this.h, this.yaw, this.pitch, this.zoom);
  final double w, h, yaw, pitch, zoom;
  @override
  bool operator ==(Object o) =>
      o is _ProjectionKey &&
      w == o.w &&
      h == o.h &&
      yaw == o.yaw &&
      pitch == o.pitch &&
      zoom == o.zoom;
  @override
  int get hashCode => Object.hash(w, h, yaw, pitch, zoom);
}

class _Mat {
  const _Mat(
    this.name,
    this.color,
    this.image,
    this.tileS,
    this.tileT,
    this.doubleSided,
    this.unlit,
  );
  final String name;
  final ui.Color color;
  final int? image;
  final ui.TileMode tileS, tileT;
  final bool doubleSided, unlit;
}

class _Parsed {
  const _Parsed(
    this.primitives,
    this.materials,
    this.images,
    this.meshCount,
    this.vertexCount,
    this.triangleCount,
  );
  final List<PaymentPrimitive> primitives;
  final List<_Mat> materials;
  final List<Uint8List> images;
  final int meshCount;
  final int vertexCount, triangleCount;
}

class _GlbReader {
  _GlbReader(ByteData input)
    : bytes = Uint8List.fromList(
        input.buffer.asUint8List(input.offsetInBytes, input.lengthInBytes),
      ),
      data = ByteData.sublistView(
        Uint8List.fromList(
          input.buffer.asUint8List(input.offsetInBytes, input.lengthInBytes),
        ),
      );
  static const maxBytes = 32 * 1024 * 1024,
      maxVertices = 50000,
      maxIndices = 300000,
      maxImages = 8;
  final Uint8List bytes;
  final ByteData data;
  late Map<String, dynamic> doc;
  late Uint8List bin;
  late ByteData binData;
  late List<dynamic> views, accessors, meshes, nodes;
  final primitives = <PaymentPrimitive>[],
      materials = <_Mat>[],
      images = <Uint8List>[],
      textureImages = <int, int>{},
      meshSet = <int>{};
  int vertexBudget = 0, indexBudget = 0;
  _Parsed parse() {
    if (bytes.length < 20 || bytes.length > maxBytes) {
      bad('GLB length invalid or exceeds 32 MiB');
    }
    if (data.getUint32(0, Endian.little) != 0x46546c67) {
      bad('Invalid GLB magic');
    }
    if (data.getUint32(4, Endian.little) != 2) bad('Only GLB v2 supported');
    if (data.getUint32(8, Endian.little) != bytes.length) {
      bad('Declared GLB length differs from input');
    }
    Uint8List? jsonBytes, binary;
    var offset = 12;
    while (offset < bytes.length) {
      if (bytes.length - offset < 8) bad('Truncated chunk header');
      final length = data.getUint32(offset, Endian.little),
          type = data.getUint32(offset + 4, Endian.little);
      offset += 8;
      if (length % 4 != 0 || length > bytes.length - offset) {
        bad('Invalid chunk length');
      }
      final chunk = Uint8List.sublistView(bytes, offset, offset + length);
      if (type == 0x4e4f534a) {
        if (jsonBytes != null || binary != null) {
          bad('JSON must be first and unique');
        }
        jsonBytes = chunk;
      } else if (type == 0x004e4942) {
        if (jsonBytes == null || binary != null) {
          bad('Unexpected or duplicate BIN chunk');
        }
        binary = chunk;
      }
      offset += length;
    }
    if (offset != bytes.length || jsonBytes == null || binary == null) {
      bad('GLB requires JSON and BIN chunks');
    }
    try {
      doc = Map<String, dynamic>.from(
        jsonDecode(utf8.decode(jsonBytes, allowMalformed: false)) as Map,
      );
    } catch (e) {
      bad('Invalid GLB JSON: $e');
    }
    bin = binary;
    binData = ByteData.sublistView(bin);
    validateDoc();
    views = list(doc['bufferViews'], 'bufferViews');
    accessors = list(doc['accessors'], 'accessors');
    meshes = list(doc['meshes'], 'meshes');
    nodes = list(doc['nodes'], 'nodes');
    parseImages();
    parseMaterials();
    final needsDefault =
        materials.isEmpty ||
        meshes.any(
          (m) => list(
            map(m, 'mesh')['primitives'],
            'primitives',
          ).any((p) => map(p, 'primitive')['material'] == null),
        );
    final defaultMaterial = materials.length;
    if (needsDefault) {
      materials.add(
        const _Mat(
          'Default',
          ui.Color(0xffffffff),
          null,
          ui.TileMode.clamp,
          ui.TileMode.clamp,
          false,
          false,
        ),
      );
    }
    final scenes = list(doc['scenes'], 'scenes', optional: true),
        roots = <int>[];
    if (scenes.isNotEmpty) {
      final s = integer(doc['scene'] ?? 0, 'scene');
      if (s < 0 || s >= scenes.length) bad('Default scene out of range');
      for (final n in list(map(scenes[s], 'scene')['nodes'], 'scene.nodes')) {
        roots.add(integer(n, 'scene node'));
      }
    } else {
      final children = <int>{};
      for (final v in nodes) {
        for (final c in list(
          map(v, 'node')['children'],
          'children',
          optional: true,
        )) {
          children.add(integer(c, 'child'));
        }
      }
      for (var i = 0; i < nodes.length; i++) {
        if (!children.contains(i)) roots.add(i);
      }
    }
    final active = <int>{};
    for (final n in roots) {
      visit(n, identity4, active, defaultMaterial);
    }
    if (primitives.isEmpty) bad('Selected scene has no triangles');
    return _Parsed(
      List.unmodifiable(primitives),
      List.unmodifiable(materials),
      List.unmodifiable(images),
      meshSet.length,
      vertexBudget,
      indexBudget ~/ 3,
    );
  }

  void validateDoc() {
    if (map(doc['asset'], 'asset')['version'] != '2.0') {
      bad('glTF asset.version must be 2.0');
    }
    for (final e in list(
      doc['extensionsRequired'],
      'extensionsRequired',
      optional: true,
    )) {
      if (e != 'KHR_materials_unlit') bad('Required extension $e unsupported');
    }
    for (final k in ['animations', 'skins', 'cameras']) {
      if (list(doc[k], k, optional: true).isNotEmpty) bad('$k unsupported');
    }
    final buffers = list(doc['buffers'], 'buffers');
    if (buffers.length != 1) bad('Exactly one embedded buffer required');
    final b = map(buffers.single, 'buffer');
    if (b.containsKey('uri')) bad('External/data URI buffer unsupported');
    final declared = integer(b['byteLength'], 'buffer.byteLength');
    if (declared < 0 || declared > bin.length || bin.length - declared > 3) {
      bad('BIN does not match declared byteLength');
    }
  }

  void parseImages() {
    final defs = list(doc['images'], 'images', optional: true);
    if (defs.length > maxImages) bad('Too many images');
    for (final v in defs) {
      final m = map(v, 'image');
      if (m.containsKey('uri')) bad('External/data URI image unsupported');
      if (m['mimeType'] != 'image/png' && m['mimeType'] != 'image/jpeg') {
        bad('Only PNG/JPEG images supported');
      }
      images.add(
        Uint8List.fromList(
          viewBytes(integer(m['bufferView'], 'image.bufferView')),
        ),
      );
    }
    final samplers = list(doc['samplers'], 'samplers', optional: true),
        textures = list(doc['textures'], 'textures', optional: true);
    for (var i = 0; i < textures.length; i++) {
      final t = map(textures[i], 'texture');
      if (t.containsKey('extensions')) bad('Texture extensions unsupported');
      final image = integer(t['source'], 'texture.source');
      if (image < 0 || image >= images.length) {
        bad('Texture source out of range');
      }
      final si = t['sampler'] == null ? null : integer(t['sampler'], 'sampler');
      if (si != null && (si < 0 || si >= samplers.length)) {
        bad('Sampler index out of range');
      }
      textureImages[i] = image;
    }
  }

  void parseMaterials() {
    for (final v in list(doc['materials'], 'materials', optional: true)) {
      final m = map(v, 'material');
      if (m['alphaMode'] != null && m['alphaMode'] != 'OPAQUE') {
        bad('Only opaque materials supported');
      }
      final ext = m['extensions'] == null
          ? <String, dynamic>{}
          : map(m['extensions'], 'extensions');
      for (final k in ext.keys) {
        if (k != 'KHR_materials_unlit') {
          bad('Material extension $k unsupported');
        }
      }
      final unlit = ext.containsKey('KHR_materials_unlit');
      final p = map(
            m['pbrMetallicRoughness'] ?? <String, dynamic>{},
            'pbrMetallicRoughness',
          ),
          factor = p['baseColorFactor'] == null
              ? [1.0, 1.0, 1.0, 1.0]
              : nums(p['baseColorFactor'], 'baseColorFactor', 4);
      if (factor.any((x) => x < 0 || x > 1)) {
        bad('baseColorFactor out of range');
      }
      int? image;
      var ts = ui.TileMode.clamp, tt = ui.TileMode.clamp;
      if (p['baseColorTexture'] != null) {
        final info = map(p['baseColorTexture'], 'baseColorTexture');
        if ((info['texCoord'] ?? 0) != 0 || info.containsKey('extensions')) {
          bad('Only TEXCOORD_0 base-color maps supported');
        }
        final ti = integer(info['index'], 'texture index');
        image = textureImages[ti];
        if (image == null) bad('baseColorTexture index invalid');
        final tex = map(list(doc['textures'], 'textures')[ti], 'texture'),
            samplers = list(doc['samplers'], 'samplers', optional: true),
            si = tex['sampler'] == null
                ? null
                : integer(tex['sampler'], 'sampler'),
            s = si == null ? <String, dynamic>{} : map(samplers[si], 'sampler');
        ts = tile(s['wrapS'] ?? 10497);
        tt = tile(s['wrapT'] ?? 10497);
      }
      materials.add(
        _Mat(
          (m['name'] as String?) ?? ('Material ${materials.length}'),
          ui.Color.fromARGB(
            (factor[3] * 255).round(),
            (factor[0] * 255).round(),
            (factor[1] * 255).round(),
            (factor[2] * 255).round(),
          ),
          image,
          ts,
          tt,
          m['doubleSided'] == true,
          unlit,
        ),
      );
    }
  }

  ui.TileMode tile(Object v) => switch (integer(v, 'wrap mode')) {
    33071 => ui.TileMode.clamp,
    33648 => ui.TileMode.mirror,
    10497 => ui.TileMode.repeated,
    _ => throw const FormatException('Unsupported texture wrap mode'),
  };
  void visit(
    int index,
    List<double> parent,
    Set<int> active,
    int defaultMaterial,
  ) {
    if (index < 0 || index >= nodes.length) bad('Node index out of range');
    if (!active.add(index)) bad('Node hierarchy cycle');
    final n = map(nodes[index], 'node');
    if (n.containsKey('weights')) bad('Node morph weights unsupported');
    final world = multiply4(parent, nodeMatrix(n));
    if (n['mesh'] != null) {
      final mi = integer(n['mesh'], 'node.mesh');
      if (mi < 0 || mi >= meshes.length) bad('Mesh index out of range');
      meshSet.add(mi);
      final mesh = map(meshes[mi], 'mesh');
      if (mesh.containsKey('weights')) bad('Mesh morph weights unsupported');
      final meshName = (mesh['name'] as String?) ?? ('Mesh $mi');
      for (final item in list(mesh['primitives'], 'primitives')) {
        final p = map(item, 'primitive');
        if (p.containsKey('extensions') || p.containsKey('targets')) {
          bad('Primitive extensions/morphs unsupported');
        }
        if ((p['mode'] ?? 4) != 4) bad('Only triangle primitives supported');
        final attrs = map(p['attributes'], 'attributes');
        for (final k in attrs.keys) {
          if (!{'POSITION', 'NORMAL', 'TEXCOORD_0'}.contains(k)) {
            bad('Attribute $k unsupported');
          }
        }
        if (attrs['POSITION'] == null) bad('POSITION required');
        final pos = floats(
              integer(attrs['POSITION'], 'POSITION'),
              3,
              'POSITION',
            ),
            count = pos.length ~/ 3;
        vertexBudget += count;
        if (vertexBudget > maxVertices) bad('Vertex budget exceeded');
        final norm = attrs['NORMAL'] == null
                ? null
                : floats(integer(attrs['NORMAL'], 'NORMAL'), 3, 'NORMAL'),
            uv = attrs['TEXCOORD_0'] == null
                ? Float32List(count * 2)
                : floats(
                    integer(attrs['TEXCOORD_0'], 'TEXCOORD_0'),
                    2,
                    'TEXCOORD_0',
                  );
        if (norm != null && norm.length != count * 3) {
          bad('NORMAL count mismatch');
        }
        if (uv.length != count * 2) bad('TEXCOORD_0 count mismatch');
        final ix = p['indices'] == null
            ? Uint32List.fromList(List.generate(count, (i) => i))
            : indexData(integer(p['indices'], 'indices'));
        if (ix.isEmpty || ix.length % 3 != 0) {
          bad('Triangle index count invalid');
        }
        indexBudget += ix.length;
        if (indexBudget > maxIndices) bad('Index budget exceeded');
        for (final i in ix) {
          if (i >= count) bad('Index outside POSITION');
        }
        final normals = norm ?? genNormals(pos, ix),
            outP = Float32List(pos.length),
            outN = Float32List(normals.length);
        for (var i = 0; i < count; i++) {
          final k = i * 3,
              q = point(world, pos[k], pos[k + 1], pos[k + 2]),
              r = normal(world, normals[k], normals[k + 1], normals[k + 2]);
          outP[k] = q.$1;
          outP[k + 1] = q.$2;
          outP[k + 2] = q.$3;
          outN[k] = r.$1;
          outN[k + 1] = r.$2;
          outN[k + 2] = r.$3;
        }
        final mat = p['material'] == null
            ? defaultMaterial
            : integer(p['material'], 'material');
        if (mat < 0 || mat >= materials.length) {
          bad('Material index out of range');
        }
        primitives.add(
          PaymentPrimitive(
            name: (n['name'] as String?) ?? meshName,
            positions: outP,
            normals: outN,
            texCoords: uv,
            indices: ix,
            materialIndex: mat,
          ),
        );
      }
    }
    for (final c in list(n['children'], 'children', optional: true)) {
      visit(integer(c, 'child'), world, active, defaultMaterial);
    }
    active.remove(index);
  }

  Float32List floats(int i, int c, String label) {
    final a = accessor(i, label);
    if (a['componentType'] != 5126) bad('$label must float32');
    return Float32List.fromList(
      read(i, c, 5126, label).map((n) => n.toDouble()).toList(),
    );
  }

  Uint32List indexData(int i) {
    final a = accessor(i, 'indices');
    if (a['type'] != 'SCALAR') bad('indices must SCALAR');
    final t = integer(a['componentType'], 'index type');
    if (![5121, 5123, 5125].contains(t)) {
      bad('Indices must unsigned byte/short/int');
    }
    return Uint32List.fromList(
      read(i, 1, t, 'indices').map((n) => n.toInt()).toList(),
    );
  }

  Map<String, dynamic> accessor(int i, String label) {
    if (i < 0 || i >= accessors.length) bad('$label accessor out of range');
    return map(accessors[i], 'accessor');
  }

  List<num> read(int i, int components, int component, String label) {
    final a = accessor(i, label);
    if (a.containsKey('sparse')) bad('Sparse accessors unsupported');
    if (a['normalized'] == true) bad('$label normalized unsupported');
    if (integer(a['componentType'], 'componentType') != component) {
      bad('$label component mismatch');
    }
    final count = integer(a['count'], 'accessor.count');
    if (count <= 0 || count > maxIndices) bad('$label count invalid');
    final nc = switch (a['type']) {
      'SCALAR' => 1,
      'VEC2' => 2,
      'VEC3' => 3,
      'VEC4' => 4,
      _ => throw FormatException('$label type unsupported'),
    };
    if (nc != components) bad('$label shape mismatch');
    final size = switch (component) {
          5121 => 1,
          5123 => 2,
          5125 || 5126 => 4,
          _ => throw const FormatException('Component unsupported'),
        },
        view = bufferView(integer(a['bufferView'], 'bufferView')),
        off = integer(a['byteOffset'] ?? 0, 'byteOffset'),
        stride = view.$3 ?? size * components;
    if (off < 0 ||
        off % size != 0 ||
        stride < size * components ||
        stride % size != 0 ||
        off + (count - 1) * stride + size * components > view.$2) {
      bad('$label byte range/alignment invalid');
    }
    final values = <num>[];
    for (var x = 0; x < count; x++) {
      for (var c = 0; c < components; c++) {
        final at = view.$1 + off + x * stride + c * size,
            v = switch (component) {
              5121 => binData.getUint8(at),
              5123 => binData.getUint16(at, Endian.little),
              5125 => binData.getUint32(at, Endian.little),
              5126 => binData.getFloat32(at, Endian.little),
              _ => 0,
            };
        if (v is double && !v.isFinite) bad('$label contains NaN/infinity');
        values.add(v);
      }
    }
    return values;
  }

  (int, int, int?) bufferView(int i) {
    if (i < 0 || i >= views.length) bad('bufferView out of range');
    final v = map(views[i], 'bufferView');
    if (integer(v['buffer'], 'buffer') != 0) bad('Only buffer 0 supported');
    final o = integer(v['byteOffset'] ?? 0, 'byteOffset'),
        l = integer(v['byteLength'], 'byteLength'),
        s = v['byteStride'] == null
            ? null
            : integer(v['byteStride'], 'byteStride');
    if (o < 0 || l < 0 || o > bin.length || l > bin.length - o) {
      bad('bufferView outside BIN');
    }
    if (s != null && (s < 4 || s > 252)) bad('byteStride invalid');
    return (o, l, s);
  }

  Uint8List viewBytes(int i) {
    final v = bufferView(i);
    if (v.$3 != null) bad('Image view interleaved');
    return Uint8List.sublistView(bin, v.$1, v.$1 + v.$2);
  }

  Float32List genNormals(Float32List p, Uint32List ix) {
    final n = Float32List(p.length);
    for (var t = 0; t < ix.length; t += 3) {
      final a = ix[t] * 3,
          b = ix[t + 1] * 3,
          c = ix[t + 2] * 3,
          ux = p[b] - p[a],
          uy = p[b + 1] - p[a + 1],
          uz = p[b + 2] - p[a + 2],
          vx = p[c] - p[a],
          vy = p[c + 1] - p[a + 1],
          vz = p[c + 2] - p[a + 2],
          x = uy * vz - uz * vy,
          y = uz * vx - ux * vz,
          z = ux * vy - uy * vx;
      for (final k in [a, b, c]) {
        n[k] += x;
        n[k + 1] += y;
        n[k + 2] += z;
      }
    }
    for (var k = 0; k < n.length; k += 3) {
      final l = math.sqrt(
        n[k] * n[k] + n[k + 1] * n[k + 1] + n[k + 2] * n[k + 2],
      );
      if (l > 0) {
        n[k] /= l;
        n[k + 1] /= l;
        n[k + 2] /= l;
      } else {
        n[k + 2] = 1;
      }
    }
    return n;
  }

  List<double> nodeMatrix(Map<String, dynamic> n) {
    if (n.containsKey('matrix') &&
        ['translation', 'rotation', 'scale'].any(n.containsKey)) {
      bad('Node combines matrix and TRS');
    }
    if (n['matrix'] != null) return nums(n['matrix'], 'matrix', 16);
    final t = n['translation'] == null
            ? [0.0, 0.0, 0.0]
            : nums(n['translation'], 'translation', 3),
        s = n['scale'] == null ? [1.0, 1.0, 1.0] : nums(n['scale'], 'scale', 3),
        q = n['rotation'] == null
            ? [0.0, 0.0, 0.0, 1.0]
            : nums(n['rotation'], 'rotation', 4),
        ql = math.sqrt(q.fold<double>(0, (v, x) => v + x * x));
    if (ql < 1e-12) bad('Zero quaternion');
    final x = q[0] / ql,
        y = q[1] / ql,
        z = q[2] / ql,
        w = q[3] / ql,
        xx = x * x,
        yy = y * y,
        zz = z * z,
        xy = x * y,
        xz = x * z,
        yz = y * z,
        wx = w * x,
        wy = w * y,
        wz = w * z;
    return [
      (1 - 2 * (yy + zz)) * s[0],
      2 * (xy + wz) * s[0],
      2 * (xz - wy) * s[0],
      0,
      2 * (xy - wz) * s[1],
      (1 - 2 * (xx + zz)) * s[1],
      2 * (yz + wx) * s[1],
      0,
      2 * (xz + wy) * s[2],
      2 * (yz - wx) * s[2],
      (1 - 2 * (xx + yy)) * s[2],
      0,
      t[0],
      t[1],
      t[2],
      1,
    ];
  }

  (double, double, double) point(
    List<double> m,
    double x,
    double y,
    double z,
  ) => (
    m[0] * x + m[4] * y + m[8] * z + m[12],
    m[1] * x + m[5] * y + m[9] * z + m[13],
    m[2] * x + m[6] * y + m[10] * z + m[14],
  );
  (double, double, double) normal(
    List<double> m,
    double x,
    double y,
    double z,
  ) {
    final a = m[0],
        b = m[4],
        c = m[8],
        d = m[1],
        e = m[5],
        f = m[9],
        g = m[2],
        h = m[6],
        i = m[10],
        c00 = e * i - f * h,
        c01 = f * g - d * i,
        c02 = d * h - e * g,
        c10 = c * h - b * i,
        c11 = a * i - c * g,
        c12 = b * g - a * h,
        c20 = b * f - c * e,
        c21 = c * d - a * f,
        c22 = a * e - b * d,
        det = a * c00 + b * c01 + c * c02;
    if (det.abs() < 1e-15) bad('Singular normal transform');
    var nx = (c00 * x + c01 * y + c02 * z) / det,
        ny = (c10 * x + c11 * y + c12 * z) / det,
        nz = (c20 * x + c21 * y + c22 * z) / det;
    final l = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (l > 0) {
      nx /= l;
      ny /= l;
      nz /= l;
    }
    return (nx, ny, nz);
  }

  List<double> multiply4(List<double> a, List<double> b) {
    final r = List<double>.filled(16, 0);
    for (var c = 0; c < 4; c++) {
      for (var y = 0; y < 4; y++) {
        for (var k = 0; k < 4; k++) {
          r[c * 4 + y] += a[k * 4 + y] * b[c * 4 + k];
        }
      }
    }
    return r;
  }

  Never bad(String message) => throw FormatException(message);
}

const identity4 = <double>[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];
Map<String, dynamic> map(Object? v, String l) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return Map<String, dynamic>.from(v);
  throw FormatException('$l must object');
}

List<dynamic> list(Object? v, String l, {bool optional = false}) {
  if (v == null && optional) return const [];
  if (v is List) return v;
  throw FormatException('$l must array');
}

int integer(Object? v, String l) {
  if (v is int) return v;
  if (v is num && v.isFinite && v == v.roundToDouble()) return v.toInt();
  throw FormatException('$l must integer');
}

List<double> nums(Object? v, String l, int n) {
  if (v is! List || v.length != n) {
    throw FormatException('$l must contain $n numbers');
  }
  final r = <double>[];
  for (final x in v) {
    if (x is! num || !x.isFinite) {
      throw FormatException('$l contains non-finite number');
    }
    r.add(x.toDouble());
  }
  return r;
}
