import 'package:flutter_test/flutter_test.dart';
import 'package:runners_app/models/geo_point.dart';
import 'package:runners_app/models/runner_task.dart';
import 'package:runners_app/tasks/view/errand_map.dart';

void main() {
  test('an accepted errand routes the runner to pickup, then to dropoff', () {
    const here = GeoPoint(lat: -15.39, lng: 28.31);
    const pickup = GeoPoint(lat: -15.42, lng: 28.28);
    const dropoff = GeoPoint(lat: -15.45, lng: 28.35);
    const task = RunnerTask(
      id: 'task-1',
      requesterId: 'user-1',
      title: 'Sweep the yard',
      description: '',
      taskType: 'home_chore',
      status: 'assigned',
      pickupAddress: 'Home',
      dropoffAddress: 'Home',
      estimatedCost: '30',
      pickupLocation: pickup,
      dropoffLocation: dropoff,
    );

    expect(runnerRoutes(task, here), [
      [pickup, dropoff],
      [here, pickup],
    ]);
  });

  test('a home chore at one house routes the runner only to that house', () {
    const here = GeoPoint(lat: -15.39, lng: 28.31);
    const house = GeoPoint(lat: -15.42, lng: 28.28);
    const task = RunnerTask(
      id: 'task-2',
      requesterId: 'user-1',
      title: 'Sweep the yard',
      description: '',
      taskType: 'home_chore',
      status: 'assigned',
      pickupAddress: 'Home',
      dropoffAddress: 'Home',
      estimatedCost: '30',
      pickupLocation: house,
      dropoffLocation: house,
    );

    expect(runnerRoutes(task, here), [
      [here, house],
    ]);
  });
}
