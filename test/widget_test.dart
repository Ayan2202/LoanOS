import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lendos_lite/src/auth/login_page.dart';
import 'package:lendos_lite/src/auth/sign_up_page.dart';
import 'package:lendos_lite/src/supabase_config.dart';

void main() {
  test('SupabaseConfig has LoanOS project defaults', () {
    expect(
      SupabaseConfig.url,
      'https://mayxcqyitnwdggcqkskc.supabase.co',
    );
    expect(SupabaseConfig.publishableKey, isNotEmpty);
  });

  testWidgets('LoginPage renders Liquid Glass UI and navigates to SignUpPage',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: LoginPage()),
      ),
    );

    expect(find.text('LoanOS'), findsOneWidget);
    expect(find.text('Welcome Back'), findsOneWidget);
    expect(find.text('Keep me signed in'), findsOneWidget);
    expect(find.text('Forgot Password?'), findsOneWidget);
    expect(find.text('Login'), findsOneWidget);
    expect(find.text('Sign Up'), findsOneWidget);

    await tester.ensureVisible(find.text('Sign Up'));
    await tester.pump();
    await tester.tap(find.text('Sign Up'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Create Your Account'), findsOneWidget);
    expect(find.text('Create Account'), findsOneWidget);
    expect(find.text('Strength: Enter password'), findsOneWidget);
  });

  testWidgets('SignUpPage updates password strength and navigates to LoginPage',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: SignUpPage()),
      ),
    );

    final passwordField = find.widgetWithText(TextFormField, 'Minimum 8 characters');
    await tester.enterText(passwordField, 'abc');
    await tester.pump();
    expect(find.text('Strength: Weak'), findsOneWidget);

    await tester.enterText(passwordField, 'StrongPass1!');
    await tester.pump();
    expect(find.text('Strength: Strong'), findsOneWidget);

    await tester.ensureVisible(find.text('Login'));
    await tester.pump();
    await tester.tap(find.text('Login'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Welcome Back'), findsOneWidget);
  });
}
