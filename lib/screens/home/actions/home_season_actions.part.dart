part of '../../home_screen.dart';

mixin _HomeSeasonActions on _HomeStateBase {
  @override
  Future<void> _loadSeasonCache() async {
    try {
      final snapshot = SeasonSnapshot.tryParse(
        await _repo.readSetting(SeasonService.cacheKey),
      );
      if (mounted && snapshot?.isCurrentDay == true) {
        setState(() => _seasonSnapshot = snapshot);
      }
    } catch (error, stackTrace) {
      debugPrint('시즌 캐시 불러오기 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> _refreshSeason() async {
    if (_seasonBusy || _seasonSnapshot?.isCurrentDay == true) return;
    setState(() => _seasonBusy = true);
    try {
      final snapshot = await _seasonService.fetchSeoul();
      await _repo.writeSetting(
        SeasonService.cacheKey,
        jsonEncode(snapshot.toJson()),
      );
      if (!mounted) return;
      setState(() {
        _seasonSnapshot = snapshot;
        _seasonResetTaps = 0;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('시즌 정보 반영: ${snapshot.summary}')));
    } catch (error, stackTrace) {
      debugPrint('시즌 정보 확인 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('시즌 확인 실패: ${_seasonFailureMessage(error)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _seasonBusy = false);
    }
  }

  Future<void> _tapSeasonCacheControl() async {
    if (_seasonBusy) return;
    final next = _seasonResetTaps + 1;
    if (next < 5) {
      setState(() => _seasonResetTaps = next);
      return;
    }
    await _repo.deleteSetting(SeasonService.cacheKey);
    if (!mounted) return;
    setState(() {
      _seasonSnapshot = null;
      _seasonResetTaps = 0;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('시즌 정보를 다시 불러올 수 있습니다.')));
  }
}
