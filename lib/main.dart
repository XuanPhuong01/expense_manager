import 'widgets/category_scope.dart';
import 'screens/app_shell.dart';
import 'theme/app_theme.dart';

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'firebase_options.dart';
import 'screens/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Quản lý chi tiêu cá nhân',
      theme: AppTheme.light,
      builder: (context, child) => CategoryHost(child: child!),
      home: const AuthGate(),
    );
  }
}

// Kiểm tra người dùng đã đăng nhập hay chưa
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (snapshot.hasError) {
          return const Scaffold(
            body: Center(child: Text('Lỗi kiểm tra trạng thái đăng nhập')),
          );
        }

        if (snapshot.hasData) {
          return AppShell(key: ValueKey(snapshot.data!.uid));
        }

        return const LoginScreen();
      },
    );
  }
}
