// lib/screens/input/verb_simple_input_screen.dart
import 'package:flutter/material.dart';
import 'package:langbat/src/repos/term_repository.dart';

class VerbSimpleInputScreen extends StatefulWidget {
  const VerbSimpleInputScreen({super.key});

  @override
  _VerbSimpleInputScreenState createState() => _VerbSimpleInputScreenState();
}

class _VerbSimpleInputScreenState extends State<VerbSimpleInputScreen> {
  // 동사 원형을 입력받기 위한 별도의 컨트롤러
  final TextEditingController _verbController = TextEditingController();
  // 모든 동사 관련 데이터를 한 번에 입력받는 컨트롤러
  final TextEditingController _bulkInputController = TextEditingController();

  final _terms = TermRepository();

  Future<void> _saveBulkData() async {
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
    _verbController.dispose();
    _bulkInputController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("동사 간단 입력"),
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
            // 모든 정보를 한 번에 입력받는 필드
            Expanded(
              child: TextField(
                controller: _bulkInputController,
                decoration: const InputDecoration(
                  labelText: "모든 정보를 한 번에 입력하세요\n\n"
                      "예시:\n"
                      "뜻: 말하다\n"
                      "현재: hablo, hablas, habla, hablamos, habláis, hablan\n"
                      "과거: hablé, hablaste, habló, hablamos, hablasteis, hablaron\n"
                      "불완료: hablaba, hablabas, hablaba, hablábamos, hablabais, hablaban\n"
                      "미래: hablaré, hablarás, hablará, hablaremos, hablaréis, hablarán\n"
                      "접속법: hable, hables, hable, hablemos, habléis, hablen\n"
                      "명령법: habla, hable, hablemos, hablad, hablen\n"
                      "초급예문: Acepto tu ayuda.\n"
                      "중급예문: Cuando era niño, aceptaba todo sin preguntar.\n"
                      "고급예문: Es importante que aceptemos nuestras diferencias.",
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
