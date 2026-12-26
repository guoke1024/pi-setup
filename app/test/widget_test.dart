import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pi_setup_app/main.dart';

void main() {
  testWidgets('连接页显示连接表单', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(PiSetupApp(prefs: prefs));
    await tester.pumpAndSettle();

    expect(find.text('Pi Setup'), findsOneWidget);
    expect(find.text('连接树莓派'), findsOneWidget);
    expect(find.text('连接'), findsOneWidget);
    expect(find.text('树莓派 IP 地址'), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
  });
}
