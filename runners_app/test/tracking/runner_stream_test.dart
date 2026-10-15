import 'package:flutter_test/flutter_test.dart';
import 'package:runners_app/tracking/cubit/tracking_cubit.dart';

void main() {
  test('a runner streams location while they are on the way', () {
    expect(runnerStreamsLocation('assigned'), isTrue);
    expect(runnerStreamsLocation('runner_arrived'), isTrue);
    expect(runnerStreamsLocation('in_progress'), isTrue);
    expect(runnerStreamsLocation('posted'), isFalse);
    expect(runnerStreamsLocation('completed'), isFalse);
  });
}
