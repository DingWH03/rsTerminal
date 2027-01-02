part of 'files_page.dart';

// View models and shared widgets for the dual-pane file manager.

class _PaneUi {
  final TextEditingController search = TextEditingController();
  final FocusNode searchFocus = FocusNode();
  final TextEditingController path = TextEditingController();
  final FocusNode pathFocus = FocusNode();
  Timer? searchDebounce;
  Timer? autocompleteDebounce;
  bool searchInitialized = false;
  bool editingPath = false;
  bool searchOpen = false;
  bool recursive = true;
  bool regex = false;
  bool caseSensitive = false;
  bool searching = false;
  List<FileSearchResultData>? searchResults;
  String? searchQuery;
  List<String> history = [];
  int historyIndex = -1;
  String sortKey = 'name';
  bool sortAsc = true;
  bool showHidden = false;
  final Set<String> expanded = {};
  final Map<String, List<FileEntryData>> children = {};
  final Set<String> loadingChildren = {};
  final Map<String, String> childErrors = {};
  final Set<String> previewRequested = {};
  final Set<String> pendingPreview = {};
  final Map<String, List<String>> previewNames = {};
  final Map<String, int> previewCounts = {};
  Timer? previewTimer;
  bool previewFlushScheduled = false;
  int previewEpoch = 0;
  List<String> suggestions = [];
  String? lastCwd;

  void dispose() {
    searchDebounce?.cancel();
    autocompleteDebounce?.cancel();
    previewTimer?.cancel();
    search.dispose();
    searchFocus.dispose();
    path.dispose();
    pathFocus.dispose();
  }
}

class _VisibleRow {
  const _VisibleRow.entry({
    required this.entry,
    required this.relativePath,
    required this.depth,
    required this.expanded,
  }) : loading = false,
       error = null;

  const _VisibleRow.loading({required this.relativePath, required this.depth})
    : entry = null,
      expanded = true,
      loading = true,
      error = null;

  const _VisibleRow.error({
    required this.relativePath,
    required this.depth,
    required this.error,
  }) : entry = null,
       expanded = true,
       loading = false;

  final FileEntryData? entry;
  final String relativePath;
  final int depth;
  final bool expanded;
  final bool loading;
  final String? error;
}

class _ToolbarButton extends StatelessWidget {
  const _ToolbarButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final Widget icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: icon,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(
        width: AppSizes.toolbarButton,
        height: AppSizes.toolbarButton,
      ),
      style: IconButton.styleFrom(
        minimumSize: const Size(AppSizes.toolbarButton, AppSizes.toolbarButton),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
      ),
    );
  }
}

class _CtrlWheelScrollPhysics extends ClampingScrollPhysics {
  const _CtrlWheelScrollPhysics({super.parent});

  @override
  _CtrlWheelScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _CtrlWheelScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) {
    if (HardwareKeyboard.instance.isControlPressed) return false;
    return super.shouldAcceptUserOffset(position);
  }
}

const _fileScrollPhysics = _CtrlWheelScrollPhysics();

String _baseName(String path) {
  final idx = path.lastIndexOf(RegExp(r'[/\\]'));
  return idx >= 0 ? path.substring(idx + 1) : path;
}

String _relativeParent(String rel) {
  final idx = rel.lastIndexOf(RegExp(r'[/\\]'));
  return idx >= 0 ? rel.substring(0, idx) : '';
}

String _joinPath(String base, String rel) {
  if (rel.isEmpty) return base;
  final sep = base.contains('\\') && !base.contains('/') ? '\\' : '/';
  if (base.endsWith('/') || base.endsWith('\\')) return '$base$rel';
  return '$base$sep$rel';
}
