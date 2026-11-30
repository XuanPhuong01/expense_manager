import 'package:flutter/material.dart';

import 'budget_screen.dart';
import 'statistics_screen.dart';
import 'transaction_history_screen.dart';
import 'wallet_screen.dart';

/// Keep a single active tab; form screens remain separate Navigator routes.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  void _select(int index) => setState(() => _index = index);

  @override
  Widget build(BuildContext context) {
    final page = switch (_index) {
      1 => const TransactionHistoryScreen(),
      2 => const StatisticsScreen(),
      3 => const BudgetScreen(),
      _ => WalletScreen(onNavigate: _select),
    };
    return Scaffold(
      body: page,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Trang chủ',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            label: 'Giao dịch',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            label: 'Thống kê',
          ),
          NavigationDestination(
            icon: Icon(Icons.savings_outlined),
            label: 'Ngân sách',
          ),
        ],
      ),
    );
  }
}
