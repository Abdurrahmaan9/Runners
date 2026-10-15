import 'package:equatable/equatable.dart';
import 'package:runners_app/l10n/l10n.dart';
import 'package:runners_app/models/runner_task.dart';

class ErrandNotice extends Equatable {
  const new({
    required this.token,
    required this.status,
    required this.title,
    required this.runnerName,
  });

  final int token;
  final String status;
  final String title;
  final String runnerName;

  @override
  List<Object> get props => [token, status, title, runnerName];
}

ErrandNotice? noticeForUser({
  required Map<String, dynamic> payload,
  required String userId,
  required int token,
}) {
  final raw = payload['task'];
  if (raw is! Map) return null;
  final RunnerTask task;
  try {
    task = RunnerTask.fromJson(Map<String, dynamic>.from(raw));
  } on Object {
    return null;
  }

  final requester = task.requesterId == userId;
  final runner = task.runnerId == userId;
  final show = switch (task.status) {
    'assigned' || 'runner_arrived' => requester,
    'in_progress' || 'completed' || 'cancelled' => requester || runner,
    _ => false,
  };
  if (!show) return null;

  return ErrandNotice(
    token: token,
    status: task.status,
    title: task.title,
    runnerName: task.runner?.fullName ?? '',
  );
}

String? noticeMessage(AppLocalizations l10n, ErrandNotice notice) {
  final runner = notice.runnerName.trim().isEmpty
      ? l10n.aRunner
      : notice.runnerName;
  return switch (notice.status) {
    'assigned' => l10n.noticeAccepted(runner, notice.title),
    'runner_arrived' => l10n.noticeArrived(runner, notice.title),
    'in_progress' => l10n.noticeStarted(notice.title),
    'completed' => l10n.noticeCompleted(notice.title),
    'cancelled' => l10n.noticeCancelled(notice.title),
    _ => null,
  };
}
