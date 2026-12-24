import 'package:integration_test/integration_test.dart';

import '../test/mobile_navigation_test.dart' show registerNavigationChecks;
import '../test/pms_journey_test.dart' show registerPmsJourney;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerPmsJourney(device: true);
  registerNavigationChecks(device: true);
}
