import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../wallet/data/wallet_repository.dart' show friendlyError;
import '../../../wallet/presentation/wallet_widgets.dart' show sle;

/// Admin user directory: search by name, email or phone; see wallet balance
/// and recent cancellations; suspend or restore accounts (with a reason).
class AdminUsersScreen extends StatefulWidget {
  const AdminUsersScreen({super.key});

  @override
  State<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends State<AdminUsersScreen> {
  final _search = TextEditingController();
  String? _role;
  Timer? _debounce;
  List<Map<String, dynamic>> _users = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!AppConstants.isSupabaseConfigured) {
      setState(() { _loading = false; _error = 'Database not connected'; });
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final res = await Supabase.instance.client.rpc('admin_search_users',
          params: {'p_query': _search.text.trim(), 'p_role': _role, 'p_limit': 100});
      if (!mounted) return;
      setState(() {
        _users = (res as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = friendlyError(e); });
    }
  }

  Future<void> _toggle(Map<String, dynamic> u) async {
    final active = u['is_active'] == true;
    final reasonCtrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(active ? 'Suspend ${u['full_name'] ?? 'user'}?' : 'Restore ${u['full_name'] ?? 'user'}?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(active
              ? 'They are signed out, can\'t buy, top up or withdraw, and their shop is hidden. Their wallet balance stays safe.'
              : 'They can sign in and use SaloneMarket again.'),
          const SizedBox(height: 10),
          TextField(controller: reasonCtrl, maxLines: 2,
              decoration: InputDecoration(hintText: active ? 'Reason (shown to the user)' : 'Reason (for the audit log)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          ElevatedButton(
            style: active ? ElevatedButton.styleFrom(backgroundColor: SaloneColors.error) : null,
            onPressed: () => Navigator.pop(d, reasonCtrl.text.trim().isEmpty ? null : reasonCtrl.text.trim()),
            child: Text(active ? 'Suspend' : 'Restore'),
          ),
        ],
      ),
    );
    if (reason == null) return;
    try {
      await Supabase.instance.client.rpc('admin_set_user_active',
          params: {'p_user_id': u['id'], 'p_active': !active, 'p_reason': reason});
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Users')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Name, email or phone'),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 400), _load);
              },
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              for (final r in const [null, 'customer', 'vendor', 'admin'])
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(r == null ? 'All' : '${r[0].toUpperCase()}${r.substring(1)}s'),
                    selected: _role == r,
                    onSelected: (_) { setState(() => _role = r); _load(); },
                  ),
                ),
            ]),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!))
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.builder(
                          padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.of(context).padding.bottom),
                          itemCount: _users.isEmpty ? 1 : _users.length,
                          itemBuilder: (context, i) {
                            if (_users.isEmpty) {
                              return const Padding(padding: EdgeInsets.all(32), child: Text('No users found', textAlign: TextAlign.center));
                            }
                            final u = _users[i];
                            final active = u['is_active'] == true;
                            final cancels = (u['cancellations_30d'] as num?)?.toInt() ?? 0;
                            final joined = DateTime.tryParse('${u['created_at']}');
                            return Card(
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Row(children: [
                                    Expanded(
                                      child: Text(u['full_name']?.toString() ?? 'No name',
                                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                    ),
                                    Chip(
                                      label: Text(active ? (u['role'] ?? 'customer').toString() : 'SUSPENDED'),
                                      labelStyle: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                                          color: active ? SaloneColors.primary : SaloneColors.error),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ]),
                                  Text([u['email'], u['phone']].where((v) => v != null && '$v'.isNotEmpty).join(' · '),
                                      style: const TextStyle(fontSize: 12.5, color: SaloneColors.textSecondary)),
                                  if (u['shop_name'] != null) Text('Shop: ${u['shop_name']}', style: const TextStyle(fontSize: 12.5)),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Wallet ${sle((u['wallet_balance'] as num?) ?? 0)}'
                                    '${u['wallet_frozen'] == true ? ' (frozen)' : ''} · ${u['orders']} paid orders'
                                    '${joined != null ? ' · joined ${DateFormat('d MMM yyyy').format(joined)}' : ''}',
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                  if (cancels >= 3)
                                    Text('$cancels cancellations in 30 days', style: const TextStyle(color: SaloneColors.warning, fontWeight: FontWeight.w700, fontSize: 12.5)),
                                  if (u['role'] != 'admin')
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: TextButton(
                                        onPressed: () => _toggle(u),
                                        child: Text(active ? 'Suspend' : 'Restore',
                                            style: TextStyle(color: active ? SaloneColors.error : SaloneColors.success)),
                                      ),
                                    ),
                                ]),
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}
