import 'package:flutter/rendering.dart';
import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';

@Preview(
  name: 'Model dock · desktop',
  group: 'AI settings',
  size: Size(840, 560),
  brightness: Brightness.light,
)
@Preview(
  name: 'Model dock · compact large text',
  group: 'AI settings',
  size: Size(360, 640),
  brightness: Brightness.dark,
  textScaleFactor: 2,
)
Widget providerModelsViewportPreview() =>
    const _ProviderModelsViewportPreview();

class _ProviderModelsViewportPreview extends StatefulWidget {
  const _ProviderModelsViewportPreview();
  @override
  State<_ProviderModelsViewportPreview> createState() =>
      _ProviderModelsViewportPreviewState();
}

class _ProviderModelsViewportPreviewState
    extends State<_ProviderModelsViewportPreview> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final models = [for (var index = 1; index <= 20; index++) 'Model $index']
        .where((name) => name.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    return Material(
      child: ProviderModelsViewport(
        contentBuilder: (context, bottomInset) => ListView.builder(
          padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 16),
          itemCount: models.length,
          itemBuilder: (context, index) => Card(
            child: ListTile(
              title: Text(models[index]),
              subtitle: const Text('Provider model'),
            ),
          ),
        ),
        dock: SafeArea(
          minimum: const EdgeInsets.all(16),
          child: Material(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(28),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: TextField(
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(
                  hintText: 'Search models',
                  prefixIcon: Icon(Icons.search),
                  border: InputBorder.none,
                  filled: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lets models scroll beneath their floating search dock while keeping the last
/// row reachable above its actual height, including safe areas and scaled text.
class ProviderModelsViewport extends StatefulWidget {
  const ProviderModelsViewport({
    super.key,
    required this.contentBuilder,
    required this.dock,
  });

  final Widget Function(BuildContext context, double bottomInset)
  contentBuilder;
  final Widget dock;

  @override
  State<ProviderModelsViewport> createState() => _ProviderModelsViewportState();
}

class _ProviderModelsViewportState extends State<ProviderModelsViewport> {
  double _dockHeight = 80;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.contentBuilder(context, _dockHeight),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: _DockSizeReporter(
          onSize: (size) {
            if (mounted && _dockHeight != size.height) {
              setState(() => _dockHeight = size.height);
            }
          },
          child: widget.dock,
        ),
      ),
    ],
  );
}

class _DockSizeReporter extends SingleChildRenderObjectWidget {
  const _DockSizeReporter({required this.onSize, required super.child});
  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDockSizeReporter(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderDockSizeReporter renderObject,
  ) {
    renderObject.onSize = onSize;
  }
}

class _RenderDockSizeReporter extends RenderProxyBox {
  _RenderDockSizeReporter(this.onSize);
  ValueChanged<Size> onSize;
  Size? _previousSize;

  @override
  void performLayout() {
    super.performLayout();
    if (_previousSize == size) return;
    _previousSize = size;
    final measuredSize = size;
    WidgetsBinding.instance.addPostFrameCallback((_) => onSize(measuredSize));
  }
}
