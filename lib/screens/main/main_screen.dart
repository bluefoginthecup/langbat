// lib/screens/main/main_screen.dart
import 'package:flutter/material.dart';
import 'home/home_screen.dart';
import 'input/input_screen.dart';
import 'my_list/flashcard_set_list_screen.dart';
import 'my_list/my_list_screen.dart';
import 'study/study_history_screen.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  _MainScreenState createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _selectedIndex = 0;

  static const _screens = [
    HomeScreen(),
    InputScreen(),
    MyListScreen(),
    FlashcardSetListScreen(),
    StudyHistoryScreen(),
  ];

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // IndexedStack를 사용해 각 탭의 화면 상태를 유지하면서 표시합니다.
      body: IndexedStack(
        index: _selectedIndex,
        children: _screens,
      ),
      // 하단 탭 내비게이션바
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _selectedIndex,
        onTap: _onItemTapped,
        type: BottomNavigationBarType.fixed,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.home),
            label: '홈',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.edit),
            label: '입력',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.list),
            label: '내 리스트',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.school),
            label: '학습',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.calendar_month_outlined),
            label: '학습 기록',
          ),
        ],
      ),
    );
  }
}
