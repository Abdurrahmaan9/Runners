import 'package:flutter_test/flutter_test.dart';
import 'package:runners_app/home/errand_notice.dart';

void main() {
  const requester = 'user-1';
  const runner = 'user-2';

  Map<String, dynamic> payload(String status) {
    return {
      'task': {
        'id': 'task-1',
        'requester_id': requester,
        'runner_id': runner,
        'title': 'Sweep the yard',
        'description': '',
        'task_type': 'home_chore',
        'status': status,
        'pickup_address': 'Home',
        'dropoff_address': 'Home',
        'dropoff_location': {'lat': -15.4, 'lng': 28.3},
        'estimated_cost': '30',
        'runner': {'id': runner, 'full_name': 'Joseph Phiri'},
      },
    };
  }

  test('the requester hears when a runner accepts', () {
    final notice = noticeForUser(
      payload: payload('assigned'),
      userId: requester,
      token: 1,
    );

    expect(notice?.status, 'assigned');
    expect(notice?.runnerName, 'Joseph Phiri');
    expect(
      noticeForUser(payload: payload('assigned'), userId: runner, token: 1),
      isNull,
    );
  });

  test('both people hear when the errand starts', () {
    expect(
      noticeForUser(
        payload: payload('in_progress'),
        userId: requester,
        token: 2,
      )?.status,
      'in_progress',
    );
    expect(
      noticeForUser(
        payload: payload('in_progress'),
        userId: runner,
        token: 2,
      )?.status,
      'in_progress',
    );
  });

  test('an edit while the errand is still posted stays quiet', () {
    expect(
      noticeForUser(payload: payload('posted'), userId: requester, token: 3),
      isNull,
    );
  });
}
