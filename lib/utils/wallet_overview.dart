/// Wallet types are labels only; all balances still use the existing ledger.
class WalletOverview {
  static const labels = <String, String>{
    'cash': 'Tiền mặt',
    'bank': 'Ngân hàng',
    'savings': 'Tiết kiệm',
    'ewallet': 'Ví điện tử',
  };
  static String label(String type) => labels[type] ?? 'Loại ví khác';
  static ({int total, int savings, int everyday}) totals(
    Iterable<({String type, int balance})> wallets,
  ) {
    var total = 0;
    var savings = 0;
    for (final wallet in wallets) {
      total += wallet.balance;
      if (wallet.type == 'savings') {
        savings += wallet.balance;
      }
    }
    return (total: total, savings: savings, everyday: total - savings);
  }
}
