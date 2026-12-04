import 'package:flutter/material.dart';

import '../models/category_model.dart';
import '../services/category_service.dart';
import '../widgets/category_scope.dart';
import '../theme/app_theme.dart';

Future<String?> createCategory(
  BuildContext context,
  String type, {
  ExpenseCategory? existing,
}) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _CategoryEditor(type: type, existing: existing),
);

class CategoryManagementScreen extends StatefulWidget {
  const CategoryManagementScreen({super.key});
  @override
  State<CategoryManagementScreen> createState() =>
      _CategoryManagementScreenState();
}

class _CategoryManagementScreenState extends State<CategoryManagementScreen> {
  String _type = 'expense';
  bool _busy = false;
  @override
  Widget build(BuildContext context) {
    final catalog = CategoryScope.of(context);
    final ready = CategoryScope.available(context);
    final items = catalog.custom.where((c) => c.type == _type).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Danh mục của tôi')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'expense', label: Text('Khoản chi')),
              ButtonSegment(value: 'income', label: Text('Khoản thu')),
            ],
            selected: {_type},
            onSelectionChanged: _busy
                ? null
                : (v) => setState(() => _type = v.first),
          ),
          const SizedBox(height: 12),
          const Text(
            'Danh mục mặc định',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final label
                  in _type == 'expense'
                      ? CategoryCatalog.expense
                      : CategoryCatalog.income)
                Chip(label: Text(label)),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Danh mục cá nhân',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          if (!ready)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'Chờ đồng bộ danh mục để thêm hoặc chỉnh sửa.',
                style: TextStyle(color: AppColors.muted),
              ),
            ),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Tạo danh mục riêng để theo dõi những khoản thu, chi của bạn.',
              ),
            ),
          for (final item in items)
            Card(
              child: ListTile(
                leading: CircleAvatar(child: Icon(categoryIcon(item.icon))),
                title: Text(item.name),
                subtitle: Text(
                  item.archived
                      ? 'Đã lưu trữ · giữ nguyên lịch sử'
                      : 'Danh mục cá nhân',
                ),
                trailing: PopupMenuButton<String>(
                  enabled: ready && !_busy,
                  onSelected: (action) async {
                    if (action == 'edit') {
                      await createCategory(context, item.type, existing: item);
                    } else {
                      setState(() => _busy = true);
                      try {
                        await CategoryService.setArchived(item, !item.archived);
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Không thể cập nhật danh mục. Hãy thử lại.',
                              ),
                            ),
                          );
                        }
                      } finally {
                        if (mounted) {
                          setState(() => _busy = false);
                        }
                      }
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Text('Đổi tên / biểu tượng'),
                    ),
                    PopupMenuItem(
                      value: 'archive',
                      child: Text(item.archived ? 'Khôi phục' : 'Lưu trữ'),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: !ready || _busy
                ? null
                : () async {
                    await createCategory(context, _type);
                  },
            icon: const Icon(Icons.add),
            label: const Text('Tạo danh mục mới'),
          ),
          const SizedBox(height: 8),
          const Text(
            'Đổi tên không làm thay đổi số tiền. Lưu trữ chỉ ẩn khỏi lựa chọn mới; dữ liệu và ngân sách cũ được giữ lại.',
            style: TextStyle(color: AppColors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _CategoryEditor extends StatefulWidget {
  const _CategoryEditor({required this.type, this.existing});
  final String type;
  final ExpenseCategory? existing;
  @override
  State<_CategoryEditor> createState() => _CategoryEditorState();
}

class _CategoryEditorState extends State<_CategoryEditor> {
  late final _controller = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late String _icon = widget.existing?.icon ?? 'other';
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _controller.text.trim();
    if (name.isEmpty || name.length > 40) {
      setState(() => _error = 'Nhập tên từ 1 đến 40 ký tự.');
      return;
    }
    if (CategoryScope.of(context)
        .duplicateName(name, widget.type, except: widget.existing?.id)) {
      setState(() => _error = 'Tên danh mục đã tồn tại.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final id = await CategoryService.save(
        type: widget.type,
        name: name,
        icon: _icon,
        existing: widget.existing,
      );
      if (mounted) {
        Navigator.pop(context, id);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e is StateError
              ? e.message.toString()
              : 'Không thể lưu. Kiểm tra mạng và quyền truy cập.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(
        widget.existing == null ? 'Tạo danh mục' : 'Chỉnh sửa danh mục',
      ),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.type == 'income'
                ? 'Danh mục khoản thu'
                : 'Danh mục khoản chi',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            enabled: !_saving,
            maxLength: 40,
            decoration: InputDecoration(
              labelText: 'Tên danh mục',
              hintText: 'Ví dụ: Tiền nhà',
              errorText: _error,
            ),
          ),
          const Text('Biểu tượng'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final entry in categoryIcons.entries)
                ChoiceChip(
                  label: Icon(entry.value),
                  selected: _icon == entry.key,
                  onSelected: _saving
                      ? null
                      : (_) => setState(() => _icon = entry.key),
                ),
            ],
          ),
          if (_saving) const LinearProgressIndicator(),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Lưu'),
        ),
      ],
    ),
  );
}
