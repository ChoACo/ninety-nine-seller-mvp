part of '../home_screen.dart';

const _folderSelector = MethodChannel('ninety_nine/folder_selector');
const _androidExports = MethodChannel('ninety_nine/android_exports');

abstract class _HomeStateBase extends State<HomeScreen> {
  final _repo = ProductRepository();
  final _analysisCoordinator = ShopAnalysisCoordinator();
  final _appUpdateService = const AppUpdateService();
  final _openAiCredentialStore = WindowsDpapiOpenAiCredentialStore();
  final _exportPackageService = BunjangExportPackageService();
  final _seasonService = SeasonService();
  final _saleProfileStorage = const SaleProfileStorage();
  final _picker = ImagePicker();
  final _pages = const [
    '작업함',
    '묶음 확인',
    '분석 큐',
    '검수 작업대',
    '등록 대기',
    '내보내기 기록',
    '검수 목록',
    '설정',
  ];
  var _pageIndex = 0;
  var _selectedImages = <XFile>[];
  var _imageGroups = <List<XFile>>[];
  var _savedProducts = <ProductDraft>[];
  var _exportRuns = <ExportRun>[];
  var _recoverableItems = <WorkItem>[];
  var _workflowRecoveryBusy = false;
  var _busy = false;
  var _mainAnalysisBusy = false;
  var _analysisPaused = false;
  var _analysisCancelled = false;
  Completer<void>? _analysisResume;
  var _reanalysisBusy = false;
  var _reanalysisPaused = false;
  var _reanalysisStopRequested = false;
  Completer<void>? _reanalysisResume;
  ShopMode? _activeReanalysisMode;
  final _activeReanalysisIds = <String>{};
  final _cancelledReanalysisIds = <String>{};
  var _shopModeLoading = true;
  var _seasonBusy = false;
  var _seasonResetTaps = 0;
  var _adminOpening = false;
  var _updateChecking = false;
  var _updateLaunching = false;
  var _updateDialogOpen = false;
  Timer? _updateCheckTimer;
  AppUpdateManifest? _availableUpdate;
  Directory? _workingDirectory;
  SeasonSnapshot? _seasonSnapshot;
  String? _batchStatus;
  String? _lastExcelPath;
  String? _selectedReviewProductId;
  ShopMode _shopMode = ShopMode.myShop;
  SaleProfile _saleProfile = SaleProfile.general;

  @override
  void initState() {
    super.initState();
    _loadShopMode();
    _loadSaleProfile();
    _loadSaved();
    _loadSeasonCache();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !Platform.isWindows) return;
      unawaited(_ensureOpenAiCredentialConfigured());
      unawaited(_checkForUpdatesAtStartup());
      _updateCheckTimer = Timer.periodic(
        const Duration(hours: 6),
        (_) => unawaited(_checkForUpdatesAtStartup()),
      );
    });
  }

  @override
  void dispose() {
    _reanalysisStopRequested = true;
    _cancelledReanalysisIds.addAll(_activeReanalysisIds);
    _reanalysisResume?.complete();
    _reanalysisResume = null;
    _updateCheckTimer?.cancel();
    _updateCheckTimer = null;
    _analysisCoordinator.dispose();
    super.dispose();
  }

  Future<void> _loadShopMode();

  Future<void> _loadSaleProfile();

  Future<void> _loadSaved();

  Future<void> _loadSeasonCache();

  Future<void> _checkForUpdatesAtStartup();

  Future<void> _ensureOpenAiCredentialConfigured();

  String _seasonFailureMessage(Object error);
}
