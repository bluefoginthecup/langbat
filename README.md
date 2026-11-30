# langbat

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## 계정 동기화

- `홈 → 계정 → 연결된 기기`에서 현재 기기를 등록합니다. 계정당 활성 기기는
  3대입니다. 등록과 새 기기에서의 이전 기기 해제는 최근 로그인을 확인합니다.
- 클라이언트는 프로젝트의 `asia-northeast3`에 배포한 `langbatSync` 함수를
  호출합니다. 테스트 주소는 `--dart-define=LANGBAT_SYNC_URL=...`로 지정합니다.
- 운영 배포 전에 공유 Firebase 프로젝트의 기존 규칙을 확인합니다.
  `langbatSyncAccounts/{uid}` 하위 문서는 서버 전용으로 두고
  `langbatSyncMedia/{uid}`에 대한 Storage SDK 직접 접근을 차단합니다.
  다른 `match` 블록에서 해당 경로를 넓게 허용하지 않는지도 확인합니다.
  지갑 `users/{uid}.points`, 정원 `users/{uid}/gardens/main`, 포인트 로그에
  기존 앱의 직접 쓰기가 있다면 먼저 이관한 뒤 해당 직접 쓰기를 차단합니다.
  기존 계정·백업·공유 콘텐츠 경로는 별도로 검토합니다.
- 함수 실행 서비스 계정에는 Firestore, Firebase Auth 사용자 확인, Storage
  객체 접근과 서명 URL 발급 권한이 필요합니다. Functions는 Node.js 22를 씁니다.

로컬 검증

```sh
npm --prefix functions ci
node --test functions/sync.test.js
firebase --config firebase.emulator.json emulators:exec --only auth,firestore --project demo-langbat 'node --test functions/firebase-integration.test.js'
flutter test
```
