# 강의 녹음·번역 앱 (Android · Windows)

`apps/lecture-translator`(웹/서버 버전)의 **정식 설치형 앱**입니다. Flutter로 만들어 Android(APK)와
Windows(exe/MSIX)에 설치되며, 녹음 → 전사 → 번역 → 토픽 예측 → 요약까지 기기 안에서 처리하고,
결과를 **각자 로그인한 Google Drive**에 정해진 형식으로 저장합니다.

```
마이크 ──▶ ChunkedRecorder (30초 단위 m4a) ──▶ Backend
                                              ├─ direct : Whisper API(사용자 키) + Claude(사용자 키)
                                              └─ server : apps/lecture-translator FastAPI (GPU PC)
                                              ▼
                 <문서>/LectureRecorder/sessions/<id>/   ──▶  Google Drive /강의록/<id>/
```

## Google Drive 저장 형식 (고정)

| 경로 | 내용 |
| --- | --- |
| `강의록/` | 상위 폴더. 설정에서 이름 변경 가능 |
| `강의록/<YYYYMMDD_HHMMSS>/<id>.md` | 회의록. 기존 하버드 녹음 앱과 같은 레이아웃 |
| `강의록/<YYYYMMDD_HHMMSS>/<id>.json` | `{summary_md, segments[id,en,ko,t,speaker]}` (기존 형식) |
| `강의록/<YYYYMMDD_HHMMSS>/session.json` | 앱 전체 상태 (v3) |
| `강의록/<YYYYMMDD_HHMMSS>/audio/0001.m4a …` | 원본 오디오 청크 (설정에서 끌 수 있음) |

앱은 `drive.file` 권한만 요청하므로 **앱이 만든 파일만** 보고 쓸 수 있습니다. 다른 사람이 설치하면
그 사람의 Drive에 같은 구조로 저장됩니다. 요약 생성 후 자동 업로드(설정) 또는 "Drive 저장" 버튼으로 올립니다.

## 사용자 설정 (앱 안의 설정 화면)

1. **처리 방식**
   - *이 기기에서 직접*: Anthropic API 키 + (선택) OpenAI 호환 Whisper API 키. 스마트폰 단독 사용에 적합.
   - *PC 서버 경유*: `apps/lecture-translator`를 켜 둔 PC 주소(예: `http://192.168.0.10:8765`). PC의 GPU로
     faster-whisper를 돌릴 때. 번역·예측·요약도 서버가 수행하고, Drive 업로드는 앱이 합니다.
2. **녹음**: 청크 길이(15/30/60초), 자동 토픽 예측 주기, 원문/번역 언어.
3. **프로필·용어집**: 토픽 예측과 요약을 개인화합니다 (예전 앱의 "대표님 배경" 역할).
4. **Google Drive**: 아래 OAuth 설정 후 "Google 로그인 / 연결 테스트".

### Google OAuth 준비 (배포자가 1회)

Google Cloud Console → API 및 서비스 → **Google Drive API 사용 설정** → 사용자 인증 정보:

| 플랫폼 | 만들 클라이언트 | 앱에 넣는 값 |
| --- | --- | --- |
| Windows | OAuth 클라이언트 ID, 유형 **데스크톱 앱** | 클라이언트 ID + 보안 비밀 (설정 화면) |
| Android | OAuth 클라이언트 ID, 유형 **Android** (패키지 `kr.dongpyeon.lecture_recorder`, 서명 SHA-1) | 콘솔 등록만으로 동작. (선택) 웹 클라이언트 ID를 `serverClientId`에 |

OAuth 동의 화면이 "테스트" 상태면 테스트 사용자로 등록된 계정만 로그인할 수 있습니다. 가족·직원 등
여러 명이 쓰려면 각자의 Google 계정을 테스트 사용자에 추가하거나 앱을 게시하세요.

## 빌드

```powershell
# 공통 (Flutter 3.47 이상, https://docs.flutter.dev/get-started/install)
cd apps\lecture-recorder-app
flutter pub get
flutter test                      # 12개 (모델·렌더·Claude 요청·STT·서버 백엔드·설정)

# Windows (Visual Studio 2022 "C++ 데스크톱 개발" 워크로드 필요)
flutter build windows --release   # build\windows\x64\runner\Release\ 폴더를 그대로 배포
#   설치 파일(MSIX)로 만들려면: dart pub global activate msix ; dart run msix:create

# Android (Android Studio + SDK, 또는 cmdline-tools)
flutter build apk --release       # build\app\outputs\flutter-apk\app-release.apk 를 폰에 설치
#   Play 배포는 flutter build appbundle + 서명 키 설정(android/key.properties)
```

## 구조

```
lib/
  main.dart                 앱 진입, 서비스 주입(AppScope)
  models/session.dart       Session/Segment/Prediction, 기존 v1·v2 JSON 호환
  services/
    render.dart             회의록 Markdown (기존 레이아웃)
    stt.dart                OpenAI 호환 Whisper 클라이언트
    llm.dart                Claude Messages API (구조화 출력, SSE 스트리밍, refusal fallbacks)
    backend.dart            DirectBackend / ServerBackend
    recorder.dart           30초 단위 청크 녹음 (record 패키지, aacLc→wav 폴백)
    controller.dart         세션 흐름: 큐 처리·예측·요약·Drive 업로드
    storage.dart            로컬 저장 (문서 폴더)
    drive_sync.dart         Google Drive 업로드 (Android: Google Sign-In, Windows: OAuth 루프백)
    settings.dart           설정(일반: SharedPreferences, 비밀: OS 키스토어)
  pages/                    홈(세션 목록) · 녹음 · 설정
test/                       단위 테스트 (네트워크는 MockClient)
```

## 검증 상태

- `flutter analyze` 경고 0, `flutter test` 12개 통과 (Linux 컨테이너).
- Android/Windows 실기기 녹음, Google 로그인, 실제 Claude/Whisper 호출은 키와 기기가 있는 환경에서 확인이 필요합니다.
  Windows 빌드는 Windows PC에서만 가능합니다.
