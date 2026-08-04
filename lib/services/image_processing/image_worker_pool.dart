import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'image_processing_models.dart';
import 'image_worker.dart';
import '../openrouter/api_quota_monitor.dart';

final class ImageWorkerPool {
  ImageWorkerPool({
    int? workerCount,
    int? maximumConcurrentDecodes,
    int? maximumQueuedTasks,
    ApiQuotaMonitor? quotaMonitor,
  }) : workerCount = workerCount ?? defaultWorkerCount,
       maximumConcurrentDecodes =
           maximumConcurrentDecodes ??
           math.min(workerCount ?? defaultWorkerCount, 2),
       maximumQueuedTasks =
           maximumQueuedTasks ??
           math.max(2, (workerCount ?? defaultWorkerCount) * 2),
       quotaMonitor = quotaMonitor ?? ApiQuotaMonitor.instance {
    if (this.workerCount < 1 || this.workerCount > 4) {
      throw ArgumentError.value(this.workerCount, 'workerCount');
    }
    if (this.maximumConcurrentDecodes < 1 ||
        this.maximumConcurrentDecodes > this.workerCount) {
      throw ArgumentError.value(
        this.maximumConcurrentDecodes,
        'maximumConcurrentDecodes',
      );
    }
    if (this.maximumQueuedTasks < 1) {
      throw ArgumentError.value(this.maximumQueuedTasks, 'maximumQueuedTasks');
    }
    _admission = _AdmissionGate(
      this.maximumConcurrentDecodes + this.maximumQueuedTasks,
    );
    _quotaListener = _handleQuotaChanged;
    this.quotaMonitor.addListener(_quotaListener!);
  }

  static int get defaultWorkerCount =>
      math.min(4, math.max(1, Platform.numberOfProcessors - 1));

  final int workerCount;
  final int maximumConcurrentDecodes;
  final int maximumQueuedTasks;
  final ApiQuotaMonitor quotaMonitor;
  late final _AdmissionGate _admission;
  final Queue<_WorkerHandle> _idleWorkers = Queue<_WorkerHandle>();
  final Queue<_QueuedTask> _pending = Queue<_QueuedTask>();
  final List<_WorkerHandle> _workers = <_WorkerHandle>[];
  void Function()? _quotaListener;
  Future<void>? _initialization;
  bool _closed = false;
  int _running = 0;

  int get runningTaskCount => _running;
  int get queuedTaskCount => _pending.length;
  int get admittedTaskCount => _admission.inUse;
  bool get isClosed => _closed;

  Future<PreparedImage> process(ImageProcessingTask task) async {
    if (_closed) throw const ImageProcessingException('이미지 워커 풀이 종료되었습니다.');
    await _admission.acquire();
    if (_closed) {
      _admission.release();
      throw const ImageProcessingException('이미지 워커 풀이 종료되었습니다.');
    }
    try {
      await _ensureStarted();
      final queued = _QueuedTask(task);
      _pending.addLast(queued);
      _dispatch();
      return await queued.completer.future;
    } finally {
      _admission.release();
    }
  }

  Future<void> _ensureStarted() =>
      _initialization ??= _spawnWorkersWithResetOnFailure();

  Future<void> _spawnWorkersWithResetOnFailure() async {
    try {
      await _spawnWorkers();
    } on Object {
      _initialization = null;
      rethrow;
    }
  }

  Future<void> _spawnWorkers() async {
    for (var index = 0; index < workerCount; index++) {
      if (_closed) return;
      final worker = await _spawnWorker(index);
      if (_closed) {
        worker.exitPort.close();
        worker.isolate.kill(priority: Isolate.immediate);
        return;
      }
      _workers.add(worker);
      _idleWorkers.addLast(worker);
    }
  }

  Future<_WorkerHandle> _spawnWorker(int index) async {
    final ready = ReceivePort();
    final exit = ReceivePort();
    final isolate = await Isolate.spawn<SendPort>(
      imageWorkerMain,
      ready.sendPort,
      debugName: 'image-worker-$index',
      onExit: exit.sendPort,
    );
    final sendPort = await ready.first;
    ready.close();
    if (sendPort is! SendPort) {
      isolate.kill(priority: Isolate.immediate);
      exit.close();
      throw const ImageProcessingException('이미지 워커를 시작하지 못했습니다.');
    }
    final worker = _WorkerHandle(
      index: index,
      isolate: isolate,
      sendPort: sendPort,
      exitPort: exit,
    );
    exit.listen((_) => _handleWorkerExit(worker));
    return worker;
  }

  void _dispatch() {
    while (!_closed &&
        !quotaMonitor.isPaused &&
        _pending.isNotEmpty &&
        _idleWorkers.isNotEmpty &&
        _running < maximumConcurrentDecodes) {
      final worker = _idleWorkers.removeFirst();
      final queued = _pending.removeFirst();
      _execute(worker, queued);
    }
  }

  /// Fired by the quota monitor when the pause window ends (or a 429 arrives);
  /// resumes dispatching any tasks that were admitted while paused.
  void _handleQuotaChanged() {
    if (_closed || quotaMonitor.isPaused) return;
    _dispatch();
  }

  void _execute(_WorkerHandle worker, _QueuedTask queued) {
    final response = ReceivePort();
    worker.current = queued;
    worker.responsePort = response;
    _running++;
    response.first
        .then(
          (message) {
            if (message is! Map || message['ok'] is! bool) {
              throw const FormatException('invalid image worker response');
            }
            if (message['ok'] != true) {
              throw ImageProcessingException(
                message['error']?.toString() ?? '이미지를 처리하지 못했습니다.',
              );
            }
            queued.completer.complete(PreparedImage.fromWorkerMessage(message));
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!queued.completer.isCompleted) {
              queued.completer.completeError(error, stackTrace);
            }
          },
        )
        .catchError((Object error, StackTrace stackTrace) {
          if (!queued.completer.isCompleted) {
            queued.completer.completeError(
              error is ImageProcessingException
                  ? error
                  : const ImageProcessingException('이미지 워커 응답을 검증하지 못했습니다.'),
              stackTrace,
            );
          }
        })
        .whenComplete(() {
          response.close();
          if (identical(worker.current, queued)) {
            worker.current = null;
            worker.responsePort = null;
            _running--;
            if (!_closed && _workers.contains(worker)) {
              _idleWorkers.addLast(worker);
            }
            _dispatch();
          }
        });
    worker.sendPort.send(<Object?>[queued.task.toMessage(), response.sendPort]);
  }

  void _handleWorkerExit(_WorkerHandle worker) {
    worker.exitPort.close();
    _idleWorkers.remove(worker);
    _workers.remove(worker);
    final current = worker.current;
    if (current != null && !current.completer.isCompleted) {
      worker.responsePort?.close();
      worker.responsePort = null;
      worker.current = null;
      _running--;
      current.completer.completeError(
        const ImageProcessingException('이미지 워커가 예기치 않게 종료되었습니다.'),
      );
    }
    if (!_closed) {
      _spawnWorker(worker.index).then((replacement) {
        if (_closed) {
          replacement.isolate.kill(priority: Isolate.immediate);
          replacement.exitPort.close();
          return;
        }
        _workers.add(replacement);
        _idleWorkers.addLast(replacement);
        _dispatch();
      });
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    quotaMonitor.removeListener(_quotaListener!);
    _admission.close();
    while (_pending.isNotEmpty) {
      final task = _pending.removeFirst();
      if (!task.completer.isCompleted) {
        task.completer.completeError(
          const ImageProcessingException('이미지 워커 풀이 종료되었습니다.'),
        );
      }
    }
    for (final worker in List<_WorkerHandle>.of(_workers)) {
      final current = worker.current;
      if (current != null && !current.completer.isCompleted) {
        current.completer.completeError(
          const ImageProcessingException('이미지 워커 풀이 종료되었습니다.'),
        );
      }
      worker.responsePort?.close();
      worker.exitPort.close();
      worker.isolate.kill(priority: Isolate.immediate);
    }
    _workers.clear();
    _idleWorkers.clear();
  }
}

final class _QueuedTask {
  _QueuedTask(this.task);

  final ImageProcessingTask task;
  final Completer<PreparedImage> completer = Completer<PreparedImage>();
}

final class _WorkerHandle {
  _WorkerHandle({
    required this.index,
    required this.isolate,
    required this.sendPort,
    required this.exitPort,
  });

  final int index;
  final Isolate isolate;
  final SendPort sendPort;
  final ReceivePort exitPort;
  _QueuedTask? current;
  ReceivePort? responsePort;
}

final class _AdmissionGate {
  _AdmissionGate(this.maximum);

  final int maximum;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  int _inUse = 0;
  bool _closed = false;

  int get inUse => _inUse;

  Future<void> acquire() {
    if (_closed) {
      return Future<void>.error(
        const ImageProcessingException('이미지 워커 풀이 종료되었습니다.'),
      );
    }
    if (_inUse < maximum) {
      _inUse++;
      return Future<void>.value();
    }
    final waiter = Completer<void>();
    _waiters.addLast(waiter);
    return waiter.future;
  }

  void release() {
    if (_waiters.isNotEmpty && !_closed) {
      _waiters.removeFirst().complete();
      return;
    }
    if (_inUse > 0) _inUse--;
  }

  void close() {
    _closed = true;
    while (_waiters.isNotEmpty) {
      _waiters.removeFirst().completeError(
        const ImageProcessingException('이미지 워커 풀이 종료되었습니다.'),
      );
    }
  }
}
