# 강의 녹음·번역 앱 (lecture-translator)

하버드 DX 과정 수강 때 쓰던 녹음 앱의 후속 버전입니다. 원본 앱의 소스는 남아 있지 않아,
Drive `mk-lecture/` 폴더에 남은 **출력물(회의록 `.md` + `.json`)을 역분석**해 데이터 모델과
리포트 형식을 복원했고, 그 형식과 **파일 호환**을 유지한 채 기능을 고도화했습니다.

```
마이크 ──▶ 브라우저(MediaRecorder, N초 청크) ──▶ FastAPI 서버
                                                 ├─ STT  : OpenAI 호환 Whisper / 로컬 faster-whisper / 브라우저 음성인식
                                                 ├─ 번역 : Claude (claude-opus-5-5, 구조화 출력, 용어집·문맥 유지)
                                                 ├─ 예측 : 다음 30~120초 토픽 + 내가 던질 질문 3개 (프로필 기반)
                                                 └─ 요약 : 상세 강의록 / 한 문단 요약 / Action Items / 추가 학습
                                                 ▼
                                   sessions/<YYYYMMDD_HHMMSS>/  session.json · audio/ · <id>.md · <id>.json
```

## 원본 대비 달라진 점

| 항목 | 원본 (출력물로 추정) | 이번 버전 |
| --- | --- | --- |
| 전사 | 한 가지 STT | 공급자 교체 가능 (API / 로컬 GPU / 브라우저 무료) |
| 번역 | 문장 단위 | 직전 6문장 문맥 + 용어집(`glossary.json`)으로 일관성 유지 |
| 토픽 예측 | 요약 시 1회 | 녹음 중 2·5분마다 자동 갱신, 수동 즉시 실행 |
| 요약 | 세션 종료 후 | 언제든 생성, 스트리밍으로 장문 안전 |
| 저장 | `.md`+`.json` | 동일 파일 **+** 원본 오디오 청크 보존, 세션 재열람 |
| 안전장치 | – | STT 실패해도 오디오 보존, 번역 실패 시 원문 유지, 안전 분류기 거부 시 서버측 대체 모델(fallbacks) |

## 설치 (Windows PowerShell 기준)

```powershell
cd apps\lecture-translator
python -m venv .venv; .\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
winget install Gyan.FFmpeg        # 오디오 변환용 (이미 있으면 생략)

# Claude 인증: 둘 중 하나
$env:ANTHROPIC_API_KEY = "sk-ant-..."     # 또는  ant auth login

# STT 선택 (기본: OpenAI 호환 Whisper API)
$env:OPENAI_API_KEY = "sk-..."
#   로컬 GPU(OMEN/Z2):   pip install faster-whisper ; $env:LECTURE_STT_PROVIDER="faster_whisper"
#   무료/오프라인:        $env:LECTURE_STT_PROVIDER="none"  → UI에서 '브라우저 음성인식' 선택 (Chrome/Edge)

copy profile.example.md profile.md    # 토픽 예측·요약이 참고할 내 프로필. 내용 수정
python server.py                       # http://127.0.0.1:8765
```

## 사용

1. **새 세션** → 마이크·청크 길이(기본 30초) 선택 → **녹음 시작**.
2. 왼쪽에 원문/번역이 실시간으로 쌓입니다. 오른쪽 **토픽 예측**은 5분마다(설정 가능) 갱신됩니다.
3. 수업이 끝나면 **정지** → **요약 생성**. `sessions/<id>/<id>.md`, `<id>.json`이 원본 앱과 같은 형식으로 저장됩니다.
4. 예전 파일 가져오기: `python tools/import_legacy.py "G:\내 드라이브\mk-lecture"`

## 설정값 (환경변수)

| 변수 | 기본값 | 설명 |
| --- | --- | --- |
| `LECTURE_STT_PROVIDER` | `openai` | `openai` / `faster_whisper` / `none` |
| `LECTURE_STT_BASE_URL` | `https://api.openai.com/v1` | OpenAI 호환 서버 주소 (speaches, faster-whisper-server 등) |
| `LECTURE_STT_MODEL` | `whisper-1` | STT 모델명 |
| `LECTURE_FASTER_WHISPER_MODEL` | `large-v3` | 로컬 모델 (GPU 없으면 `medium` 권장) |
| `LECTURE_LLM_MODEL` | `claude-opus-5-5` | 번역·예측·요약 모델 |
| `LECTURE_LLM_EFFORT_FAST` / `_DEEP` | `low` / `high` | 번역·예측 / 요약의 사고 깊이 |
| `LECTURE_LLM_FALLBACKS` | `1` | 안전 분류기 거부 시 서버측 대체 모델 사용 (`0`이면 끔) |
| `LECTURE_SRC_LANG` / `LECTURE_TGT_LANG` | `en` / `ko` | 원문 / 번역 언어 |
| `LECTURE_SESSIONS_DIR` | `./sessions` | 저장 위치 (NAS 경로 가능) |
| `LECTURE_LLM` | `claude` | `echo`로 두면 네트워크 없이 UI 점검 가능 |

## 파일 형식 (원본과 호환)

- `<id>.json`: `{"summary_md": "...", "segments": [{"id","en","ko","t","speaker"}]}`
  초기 버전의 `[ {start,end,text,en,ko,t,speaker} ]` 리스트 형식도 읽을 수 있습니다.
- `<id>.md`: `# 회의록 <id>` → `## 요약·강의록 (AI 생성)` → `## 토픽 예측 가이드` → `# 1. 상세 강의록` …
  `# 4. 추가 학습/조사 제안` → `## 원문 transcript` (`**[HH:MM:SS]**` / `- EN:` / `- KO:`).
- `session.json`: 이번 버전의 전체 상태(v3, 상위 호환).

## 개발

```bash
pip install -r requirements.txt
python -m pytest -q tests          # STT HTTP 스텁, ffmpeg 변환, Claude 요청 형식, API 흐름 등 13개
LECTURE_LLM=echo LECTURE_STT_PROVIDER=none python server.py   # 오프라인 UI 점검
```

## REA(Reverse Engineer Anything)와의 관계

이번 복원은 출력 파일만으로 충분했습니다. 원본 앱의 실행 파일이나 Electron 빌드가 발견되면
REA(`npx rea-agents@latest setup`)로 Claude Code에 연결해 내부 로직(청크 길이, 프롬프트, STT 모델 등)을
추가로 확인할 수 있습니다. Windows에서는 x86-64 PE 읽기 전용 분석만 지원되므로 .NET/Electron 앱이면
엔진 없이도 정적 분석이 가능합니다.
