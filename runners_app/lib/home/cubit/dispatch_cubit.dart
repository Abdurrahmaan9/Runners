import 'dart:async';
import 'dart:developer';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:runners_app/home/errand_notice.dart';
import 'package:runners_app/realtime/phoenix_channel.dart';

class DispatchState extends Equatable {
  const new({this.tick = 0, this.notice});

  final int tick;
  final ErrandNotice? notice;

  @override
  List<Object?> get props => [tick, notice];
}

class DispatchCubit extends Cubit<DispatchState> {
  new({
    required TaskSocket socket,
    required String topic,
    required String userId,
  }) : _socket = socket,
       _topic = topic,
       _userId = userId,
       super(const DispatchState());

  final TaskSocket _socket;
  final String _topic;
  final String _userId;
  StreamSubscription<PhoenixMessage>? _subscription;

  Future<void> start() async {
    try {
      await _socket.connectAndJoin(_topic);
      _subscription = _socket.events.listen((message) {
        if (message.event != 'task_posted' && message.event != 'task_updated') {
          return;
        }
        if (isClosed) return;
        final token = state.tick + 1;
        final notice = message.event == 'task_updated'
            ? noticeForUser(
                payload: message.payload,
                userId: _userId,
                token: token,
              )
            : null;
        emit(DispatchState(tick: token, notice: notice));
      });
    } on Object catch (error, stackTrace) {
      log('dispatch socket failed', error: error, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> close() async {
    await _subscription?.cancel();
    await _socket.close();
    await super.close();
  }
}
