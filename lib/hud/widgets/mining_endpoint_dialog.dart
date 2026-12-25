import 'package:flutter/material.dart';

import '../mining/mining_endpoints.dart';

class MiningEndpointDialog extends StatefulWidget {
  const MiningEndpointDialog({super.key, required this.endpoints});

  final MiningEndpoints endpoints;

  @override
  State<MiningEndpointDialog> createState() => _MiningEndpointDialogState();
}

class _MiningEndpointDialogState extends State<MiningEndpointDialog> {
  final _form = GlobalKey<FormState>();
  late final _primary = TextEditingController(
    text: widget.endpoints.primary.toString(),
  );
  late final _backup = TextEditingController(
    text: widget.endpoints.backup.toString(),
  );

  @override
  void dispose() {
    _primary.dispose();
    _backup.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
      context,
      MiningEndpoints(
        primary: MiningEndpoints.parse(_primary.text)!,
        backup: MiningEndpoints.parse(_backup.text)!,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('矿物数据接口'),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _addressField('主接口', _primary),
              const SizedBox(height: 12),
              _addressField('备用接口', _backup),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () {
          _primary.text = MiningEndpoints.defaults.primary.toString();
          _backup.text = MiningEndpoints.defaults.backup.toString();
        },
        child: const Text('恢复默认'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('保存')),
    ],
  );

  Widget _addressField(String label, TextEditingController controller) =>
      TextFormField(
        controller: controller,
        keyboardType: TextInputType.url,
        autocorrect: false,
        decoration: InputDecoration(labelText: label),
        validator: (value) => MiningEndpoints.parse(value ?? '') == null
            ? '请输入 HTTPS 域名，可包含端口'
            : null,
      );
}
