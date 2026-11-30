// lib/screens/input/verb_bulk_input_screen.dart
import 'package:flutter/material.dart';
import 'package:langbat/src/repos/term_repository.dart';

class VerbBulkInputScreen extends StatefulWidget {
  // 동사 원형을 생성자 매개변수로 받지 않고, 화면 내에서 입력하도록 할 수 있음.
  const VerbBulkInputScreen({super.key});

  @override
  _VerbBulkInputScreenState createState() => _VerbBulkInputScreenState();
}

class _VerbBulkInputScreenState extends State<VerbBulkInputScreen> {
  // 하나의 텍스트 필드에서 모든 데이터를 입력받음.
  final TextEditingController _bulkInputController = TextEditingController();
  // 동사 원형을 별도로 입력받기 위한 컨트롤러
  final TextEditingController _verbController = TextEditingController();

  final _terms = TermRepository();

  Future<void> _saveBulkData() async {
    // 동사 원형은 별도의 텍스트 필드에서 받음.
    final verb = _verbController.text.trim();
    if (verb.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("동사 원형을 입력하세요.")),
      );
      return;
    }

    try {
      await _terms.addVerbFromInput(verb, _bulkInputController.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("동사 데이터가 저장되었습니다.")),
      );
      // 저장 후 입력 필드 초기화
      _verbController.clear();
      _bulkInputController.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("저장 실패: $e")),
      );
    }
  }

  @override
  void dispose() {
    _bulkInputController.dispose();
    _verbController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("동사 대량 입력"),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // 동사 원형 입력 필드
            TextField(
              controller: _verbController,
              decoration: const InputDecoration(
                labelText: "동사 원형 (예: hablar)",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            // 모든 정보를 하나의 텍스트 필드에 입력
            Expanded(
              child: TextField(
                controller: _bulkInputController,
                decoration: const InputDecoration(
                  labelText: "모든 정보를 한 번에 입력하세요",
                  border: OutlineInputBorder(),
                ),
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
              ),
            ),
            const SizedBox(height: 10),
            ElevatedButton(
              onPressed: _saveBulkData,
              child: const Text("저장"),
            ),
          ],
        ),
      ),
    );
  }
}
