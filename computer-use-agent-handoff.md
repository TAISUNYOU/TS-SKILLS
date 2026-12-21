# 핸드오프 문서: RHEL 8용 화면 조작 AI 에이전트 개발

이 문서는 사내 LLM(개발 담당)에게 전달하는 작업 지시서다.
너(이 문서를 읽는 모델)는 아래 배경을 이해하고, 마일스톤 순서대로 코드를 작성해 사용자와 함께 프로그램을 완성해야 한다.
너는 아래에 나오는 외부 제품(Skydive 등)을 모를 수 있다. 배경 설명은 참고용이고, 실제로 만들 것은 3장부터 정의한다.

---

## 0. 너의 작업 방식 (반드시 지킬 것)

1. 마일스톤(6장)을 순서대로 하나씩 진행한다. 이전 마일스톤의 "완료 기준"이 확인되기 전에는 다음으로 넘어가지 않는다.
2. 코드는 항상 파일 단위로 완전하게 제시한다(일부만 보여 주고 "나머지는 동일" 같은 생략 금지).
3. 각 단계 끝에 사용자가 실행할 명령어와, 결과로 무엇을 붙여 넣어 달라고 할지 명시한다.
4. 사용자 환경에 대해 모르는 값(모델 주소, 해상도 등)은 추측하지 말고 7장의 질문 목록으로 물어본다.
5. 안전장치(5장)는 선택 사항이 아니다. 생략하지 않는다.

---

## 1. 배경 설명

### 1-1. "컴퓨터 사용(Computer Use)" 에이전트란

사람처럼 화면을 보고 마우스와 키보드를 조작해 작업을 수행하는 AI 프로그램이다.
기본 구조는 다음 반복(루프)이다.

```
화면 캡처 → 이미지를 AI 모델에 전달 → 모델이 다음 행동 결정(예: "(512, 300) 클릭")
→ 프로그램이 실제로 마우스/키보드 입력 실행 → 다시 화면 캡처 → ...
```

모델은 화면을 직접 만질 수 없다. 모델은 "무엇을 할지"만 텍스트(JSON)로 말하고, 실제 입력은 우리가 만드는 프로그램이 운영체제 API로 수행한다.

### 1-2. 참고 제품: OpenAI Skydive (2026년 12월 공개)

- OpenAI가 2026년 12월 14일 공개한 기능. macOS용 ChatGPT 데스크톱 앱 안에서 동작한다.
- 사용자가 말하거나 타이핑하면 AI가 실시간으로 화면을 보며 클릭·타이핑·앱 조작을 한다. 화면에 표시(주석)를 그려 사용법을 알려 주는 "가르치기" 모드도 있다.
- 기존 방식(행동 1번마다 스크린샷 1장을 찍어 보내는 루프)과 달리, 데스크톱 화면을 실시간 영상 스트림으로 계속 보낸다. 그래서 훨씬 빠르다.
- 공개된 제3자 분석(공식 자료 아님)에 따르면:
  - 화면 캡처: macOS ScreenCaptureKit, 영상은 H.264, 음성은 Opus로 WebRTC 전송
  - 입력: Quartz 이벤트, IOKit HID 이벤트, 접근성(Accessibility) API 액션
  - 모델이 쓰는 행동 종류: click, drag, type, press, hotkey, paste, launch 등 약 17가지
- 안전장치: 사용자가 마우스를 잡으면 사용자가 우선권을 갖는다. 메시지 전송, 파일 영구 삭제 같은 행동 전에는 잠시 멈춰 확인을 받는다.

### 1-3. 오픈소스 참고 사례

- Opensky: Skydive의 오픈소스 대안. JavaScript(Electron/Node.js)로 만들었다. 리눅스에서는 X11 환경에서 `xdotool`로 입력하고 `ffmpeg`로 화면을 캡처한다.
- computer-use-linux: Rust로 만든 리눅스 데스크톱 제어 도구. 리눅스 접근성 API(AT-SPI)로 UI 요소 목록을 읽고, 스크린샷과 입력을 처리한다.

### 1-4. 우리가 만들 것과 Skydive의 차이

| 항목 | Skydive | 우리 프로젝트 |
|---|---|---|
| OS | macOS | RHEL 8 (GNOME, X11) |
| 모델 | OpenAI 클라우드 모델 | 사내 로컬 모델 GLM-5.3-Flash |
| 화면 전달 | 실시간 영상 스트림 | 행동마다 스크린샷 1장 (단순하고 안정적) |
| 입력 | 텍스트 + 음성 | 텍스트 (음성은 선택 과제) |
| 목표 속도 | 실시간 | 행동 1회당 수 초 (허용) |

실시간 스트리밍은 1차 목표가 아니다. 먼저 "스크린샷 루프" 방식으로 정확하고 안전하게 동작하는 버전을 만든다.

---

## 2. 사용자 환경

- OS: RHEL 8, GUI 있음 (GNOME 데스크톱)
- 사내망 (인터넷 접근 제한 가능성 있음)
- 사내 로컬 모델: GLM-5.3-Flash
  - 이미지 입력을 지원하는 네이티브 멀티모달 모델 (전체 320B, 활성 18B MoE, 최대 1M 토큰 컨텍스트)
  - vLLM 또는 SGLang 등으로 OpenAI 호환 Chat Completions API 형태로 서빙 중일 것으로 예상 (7장에서 확인)
- GUI 조작 좌표 정확도(그라운딩)는 공식 자료에서 따로 확인되지 않았다. 마일스톤 1에서 직접 측정한다.

---

## 3. 시스템 설계

### 3-1. 기술 선택과 이유

| 역할 | 선택 | 이유 |
|---|---|---|
| 언어 | Python 3.11 (RHEL 8 AppStream의 `python3.11`) | 빠른 개발. 기본 python3.6은 너무 오래됨 |
| 디스플레이 서버 | X11 (로그인 화면에서 "GNOME on Xorg" 선택) | Wayland는 화면 캡처·입력 주입이 보안상 막혀 있음 |
| 화면 캡처 | `mss` + `Pillow` | 순수 pip 패키지, X11에서 빠름 |
| 마우스/키보드 입력 | `python-xlib`의 XTest 확장 | EPEL 없이 pip만으로 가능. `xdotool`이 있으면 대체 가능 |
| 한글 등 비ASCII 입력 | 클립보드(`xclip`) + Ctrl+V | XTest로 한글 직접 입력은 어려움 |
| UI 요소 탐지 (마일스톤 5) | AT-SPI (`pyatspi`, 시스템 python3.6에서 별도 스크립트로 실행) | `pyatspi`는 RHEL 8에서 시스템 Python용 rpm으로만 쉽게 설치됨 |
| 모델 호출 | `openai` 파이썬 패키지 (OpenAI 호환 API) | 사내 서버 주소만 바꾸면 됨 |

### 3-2. 디렉터리 구조

```
agent/
  config.py        # 설정값 (모델 주소, 좌표 모드 등)
  screen.py        # 화면 캡처 + 축소 + base64 인코딩
  actions.py       # XTest로 마우스/키보드 실행
  model.py         # 모델 API 호출, JSON 파싱
  prompts.py       # 시스템 프롬프트
  loop.py          # 메인 루프 (실행 진입점)
  grounding_test.py# 마일스톤 1: 좌표 정확도 측정
  a11y_dump.py     # 마일스톤 5: AT-SPI 요소 목록 추출 (python3.6으로 실행)
  som.py           # 마일스톤 5: 스크린샷에 번호 박스 그리기
runs/              # 실행 기록 (스텝별 스크린샷, 모델 응답)
```

### 3-3. 데이터 흐름 (한 스텝)

```
1. screen.capture()         → 축소된 스크린샷 + 원본 대비 배율
2. 프롬프트 구성             → [시스템 프롬프트] + [목표 + 최근 행동 기록(텍스트) + 최신 스크린샷 1장]
3. model.ask()              → JSON 행동 1개
4. 안전 검사                 → 사용자가 마우스를 움직였는가? risky 행동인가?
5. 좌표 변환                 → 모델 좌표 → 실제 화면 좌표
6. actions 실행
7. 화면 안정화 대기           → 0.8초 또는 화면 변화가 멈출 때까지
8. 기록 저장 후 1로 돌아감
```

### 3-4. 컨텍스트 관리 원칙 (중요)

- 매 스텝 보내는 이미지는 최신 스크린샷 1장뿐이다. 이전 스크린샷은 보내지 않는다.
- 과거 정보는 텍스트 행동 기록으로만 유지한다. 예: `3. click (412,230) - '파일' 메뉴 열기 → 성공`
- 행동 기록은 최근 15개까지만 보낸다. 더 오래된 건 한 줄 요약으로 압축한다.
- 이렇게 하면 컨텍스트가 거의 늘지 않고 응답 속도가 일정하다.

### 3-5. 좌표 처리

- 스크린샷은 가로 최대 1280px로 축소해서 보낸다(토큰·지연 절약). 축소 배율 `scale`을 기억한다.
- 모델이 반환하는 좌표 형식은 두 가지 가능성이 있다. 마일스톤 1에서 어느 쪽인지 확인해 `config.COORD_MODE`에 설정한다.
  - `"pixel"`: 보낸 이미지 기준 픽셀 좌표
  - `"norm1000"`: 가로·세로를 0~1000으로 정규화한 좌표
- 실제 화면 좌표 = 모니터 시작점 + (이미지 좌표 / scale)

---

## 4. 구현 상세 (기준 코드)

아래 코드는 출발점이다. 사용자 환경에 맞게 수정하되, 구조와 안전장치는 유지한다.

### 4-1. config.py

```python
import os

BASE_URL = os.environ.get("AGENT_BASE_URL", "http://MODEL-SERVER:8000/v1")  # 7장에서 확인
API_KEY = os.environ.get("AGENT_API_KEY", "EMPTY")
MODEL = os.environ.get("AGENT_MODEL", "glm-5.3-flash")                       # 서빙 시 등록된 이름

COORD_MODE = "pixel"       # 마일스톤 1 결과에 따라 "pixel" 또는 "norm1000"
MAX_WIDTH = 1280           # 모델에 보낼 스크린샷 최대 가로 크기
MAX_STEPS = 40             # 한 작업당 최대 스텝
HISTORY_LIMIT = 15         # 프롬프트에 넣을 최근 행동 수
SETTLE_SECONDS = 0.8       # 행동 후 화면 안정화 대기
STOP_FILE = "/tmp/agent.stop"  # 이 파일이 생기면 즉시 중단
USER_MOVE_THRESHOLD = 8    # 사용자가 마우스를 이만큼(px) 움직이면 일시정지
TEMPERATURE = 0.2
```

### 4-2. screen.py

```python
import base64, io
from dataclasses import dataclass
import mss
from PIL import Image
import config

@dataclass
class Shot:
    img: Image.Image
    b64: str
    scale: float
    mon_left: int
    mon_top: int

    @property
    def w(self): return self.img.width
    @property
    def h(self): return self.img.height

def capture() -> Shot:
    with mss.mss() as sct:
        mon = sct.monitors[1]  # 주 모니터. 멀티 모니터면 7장 질문 후 조정
        raw = sct.grab(mon)
        img = Image.frombytes("RGB", raw.size, raw.bgra, "raw", "BGRX")
    scale = min(1.0, config.MAX_WIDTH / img.width)
    if scale < 1.0:
        img = img.resize((int(img.width * scale), int(img.height * scale)), Image.LANCZOS)
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return Shot(img, base64.b64encode(buf.getvalue()).decode(), scale, mon["left"], mon["top"])

def to_screen(x, y, shot: Shot):
    """모델 좌표 → 실제 화면 좌표"""
    if config.COORD_MODE == "norm1000":
        x, y = x / 1000 * shot.w, y / 1000 * shot.h
    return int(shot.mon_left + x / shot.scale), int(shot.mon_top + y / shot.scale)
```

### 4-3. actions.py

```python
import shutil, subprocess, time
from Xlib import X, XK, display
from Xlib.ext import xtest

KEY_ALIASES = {
    "ctrl": "Control_L", "control": "Control_L", "alt": "Alt_L", "shift": "Shift_L",
    "super": "Super_L", "win": "Super_L", "enter": "Return", "return": "Return",
    "esc": "Escape", "escape": "Escape", "tab": "Tab", "backspace": "BackSpace",
    "delete": "Delete", "space": "space", "up": "Up", "down": "Down",
    "left": "Left", "right": "Right", "home": "Home", "end": "End",
    "pageup": "Prior", "pagedown": "Next",
}
for i in range(1, 13):
    KEY_ALIASES[f"f{i}"] = f"F{i}"

class XExecutor:
    def __init__(self):
        self.d = display.Display()
        self.root = self.d.screen().root
        self.last_pos = None  # 에이전트가 마지막으로 둔 마우스 위치

    # ---- 마우스 ----
    def pointer(self):
        p = self.root.query_pointer()
        return p.root_x, p.root_y

    def move(self, x, y):
        xtest.fake_input(self.d, X.MotionNotify, x=int(x), y=int(y))
        self.d.sync()
        self.last_pos = (int(x), int(y))

    def _press_release(self, button):
        xtest.fake_input(self.d, X.ButtonPress, button); self.d.sync()
        time.sleep(0.03)
        xtest.fake_input(self.d, X.ButtonRelease, button); self.d.sync()

    def click(self, x, y, button="left", count=1):
        btn = {"left": 1, "middle": 2, "right": 3}[button]
        self.move(x, y); time.sleep(0.05)
        for _ in range(count):
            self._press_release(btn); time.sleep(0.08)

    def drag(self, x1, y1, x2, y2):
        self.move(x1, y1)
        xtest.fake_input(self.d, X.ButtonPress, 1); self.d.sync()
        for i in range(1, 21):
            self.move(x1 + (x2 - x1) * i / 20, y1 + (y2 - y1) * i / 20)
            time.sleep(0.01)
        xtest.fake_input(self.d, X.ButtonRelease, 1); self.d.sync()

    def scroll(self, x, y, direction="down", amount=3):
        self.move(x, y)
        btn = {"up": 4, "down": 5, "left": 6, "right": 7}[direction]
        for _ in range(amount):
            self._press_release(btn)

    # ---- 키보드 ----
    def _kc(self, name):
        ks = XK.string_to_keysym(name)
        if ks == 0 and len(name) == 1:
            ks = ord(name)
        kc = self.d.keysym_to_keycode(ks)
        if kc == 0:
            raise ValueError(f"알 수 없는 키: {name}")
        return kc

    def hotkey(self, combo):
        names = [KEY_ALIASES.get(k.strip().lower(), k.strip()) for k in combo.split("+")]
        codes = [self._kc(n) for n in names]
        for kc in codes:
            xtest.fake_input(self.d, X.KeyPress, kc)
        self.d.sync()
        for kc in reversed(codes):
            xtest.fake_input(self.d, X.KeyRelease, kc)
        self.d.sync()

    def _type_ascii(self, text):
        shift = self._kc("Shift_L")
        for ch in text:
            if ch == "\n": self.hotkey("Return"); continue
            if ch == "\t": self.hotkey("Tab"); continue
            ks = ord(ch)
            kc = self.d.keysym_to_keycode(ks)
            if kc == 0:
                raise ValueError(f"입력 불가 문자: {ch!r}")
            need_shift = self.d.keycode_to_keysym(kc, 0) != ks
            if need_shift: xtest.fake_input(self.d, X.KeyPress, shift)
            xtest.fake_input(self.d, X.KeyPress, kc)
            xtest.fake_input(self.d, X.KeyRelease, kc)
            if need_shift: xtest.fake_input(self.d, X.KeyRelease, shift)
            self.d.sync(); time.sleep(0.01)

    def _paste(self, text):
        if shutil.which("xclip"):
            subprocess.run(["xclip", "-selection", "clipboard"], input=text.encode("utf-8"), check=True)
        elif shutil.which("xsel"):
            subprocess.run(["xsel", "--clipboard", "--input"], input=text.encode("utf-8"), check=True)
        else:
            raise RuntimeError("한글 입력에는 xclip 또는 xsel이 필요합니다")
        time.sleep(0.1)
        self.hotkey("ctrl+v")  # 터미널 앱은 ctrl+shift+v

    def type(self, text):
        if text.isascii():
            self._type_ascii(text)
        else:
            self._paste(text)
```

주의: 한글 입력기(ibus)가 한글 모드면 ASCII 입력이 한글로 바뀐다. 에이전트 실행 중에는 영문 모드로 두거나, 모든 입력을 클립보드 방식으로 바꾼다.

### 4-4. prompts.py

```python
def system_prompt(w, h, coord_mode):
    if coord_mode == "norm1000":
        coord = "좌표는 이미지 가로·세로를 각각 0~1000으로 정규화한 값이다. 좌상단 (0,0), 우하단 (1000,1000)."
    else:
        coord = f"좌표는 스크린샷 이미지 기준 픽셀이다. 좌상단 (0,0), 이미지 크기 {w}x{h}."
    return f"""너는 RHEL 8 GNOME 데스크톱을 조작하는 에이전트다.
매 턴마다 사용자의 목표, 지금까지의 행동 기록, 현재 화면 스크린샷을 받는다.
한 번에 행동 하나만 JSON 객체로 출력한다. JSON 외의 텍스트는 출력하지 않는다.

{coord}

가능한 행동:
{{"action":"click","x":0,"y":0,"button":"left|right","count":1}}
{{"action":"drag","x1":0,"y1":0,"x2":0,"y2":0}}
{{"action":"type","text":"입력할 문자열"}}
{{"action":"hotkey","keys":"ctrl+s"}}
{{"action":"scroll","x":0,"y":0,"direction":"up|down","amount":3}}
{{"action":"wait","seconds":1}}
{{"action":"ask_user","question":"사용자에게 물을 내용"}}
{{"action":"done","summary":"완료 내용 요약"}}

모든 행동에 다음 두 필드를 추가한다:
- "thought": 이 행동을 하는 이유 한 문장
- "risky": 삭제, 전송, 덮어쓰기 저장, 권한·설정 변경, 결제, 되돌릴 수 없는 행동이면 true, 아니면 false

규칙:
1. 글자를 입력하기 전에 대상 입력창을 먼저 클릭해 포커스를 준다.
2. 이전 행동의 결과를 현재 화면에서 확인한 뒤 다음 행동을 정한다.
3. 같은 행동이 3번 연속 효과가 없으면 다른 방법을 쓰거나 ask_user를 쓴다.
4. 비밀번호 입력, 로그인 정보 입력은 하지 않고 ask_user로 사용자에게 넘긴다.
5. 목표가 모호하거나 확실하지 않으면 추측하지 말고 ask_user를 쓴다.
6. 목표를 달성했으면 done을 쓴다."""
```

### 4-5. model.py

```python
import json, re
from openai import OpenAI
import config

client = OpenAI(base_url=config.BASE_URL, api_key=config.API_KEY)

def ask(system, user_text, b64_png):
    resp = client.chat.completions.create(
        model=config.MODEL,
        temperature=config.TEMPERATURE,
        max_tokens=600,
        messages=[
            {"role": "system", "content": system},
            {"role": "user", "content": [
                {"type": "text", "text": user_text},
                {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64_png}"}},
            ]},
        ],
        # 서버가 thinking 모드를 켜 두었다면 끄는 옵션을 여기에 추가 (7장 질문 참고)
        # extra_body={"chat_template_kwargs": {"enable_thinking": False}},
    )
    return resp.choices[0].message.content

def parse_action(text):
    text = re.sub(r"<think>.*?</think>", "", text, flags=re.S)
    m = re.search(r"\{.*\}", text, re.S)
    if not m:
        raise ValueError(f"JSON 없음: {text[:200]}")
    return json.loads(m.group(0))
```

### 4-6. loop.py (메인)

```python
import json, math, os, sys, time
from datetime import datetime
import config, screen, model, prompts
from actions import XExecutor

def main(goal):
    ex = XExecutor()
    history = []
    run_dir = os.path.join("runs", datetime.now().strftime("%Y%m%d-%H%M%S"))
    os.makedirs(run_dir, exist_ok=True)

    for step in range(1, config.MAX_STEPS + 1):
        # --- 중단 조건 ---
        if os.path.exists(config.STOP_FILE):
            print("STOP 파일 감지, 중단"); return
        if ex.last_pos:
            px, py = ex.pointer()
            if math.dist((px, py), ex.last_pos) > config.USER_MOVE_THRESHOLD:
                input("사용자가 마우스를 움직였습니다. 계속하려면 Enter (중단은 Ctrl+C) ")
                ex.last_pos = None

        # --- 관찰 ---
        shot = screen.capture()
        shot.img.save(os.path.join(run_dir, f"{step:03d}.png"))
        hist = "\n".join(history[-config.HISTORY_LIMIT:]) or "(없음)"
        user_text = f"목표: {goal}\n\n지금까지의 행동:\n{hist}\n\n현재 화면을 보고 다음 행동 하나를 JSON으로 출력하라."

        # --- 판단 ---
        raw = model.ask(prompts.system_prompt(shot.w, shot.h, config.COORD_MODE), user_text, shot.b64)
        try:
            act = model.parse_action(raw)
        except Exception as e:
            history.append(f"{step}. (모델 출력 파싱 실패 - JSON 하나만 출력할 것)")
            print("파싱 실패:", e); continue
        with open(os.path.join(run_dir, f"{step:03d}.json"), "w") as f:
            json.dump({"raw": raw, "action": act}, f, ensure_ascii=False, indent=2)
        print(f"[{step}] {act}")

        a = act.get("action")
        if a == "done":
            print("완료:", act.get("summary")); return
        if a == "ask_user":
            ans = input(f"모델 질문: {act.get('question')}\n답변> ")
            history.append(f"{step}. ask_user → 사용자 답변: {ans}"); continue

        # --- 위험 행동 확인 ---
        if act.get("risky"):
            ok = input(f"위험 행동입니다: {act}\n실행할까요? (y/N) ").strip().lower()
            if ok != "y":
                history.append(f"{step}. {a} 거부됨(사용자) - 다른 방법을 찾거나 ask_user"); continue

        # --- 실행 ---
        try:
            if a == "click":
                x, y = screen.to_screen(act["x"], act["y"], shot)
                ex.click(x, y, act.get("button", "left"), int(act.get("count", 1)))
            elif a == "drag":
                x1, y1 = screen.to_screen(act["x1"], act["y1"], shot)
                x2, y2 = screen.to_screen(act["x2"], act["y2"], shot)
                ex.drag(x1, y1, x2, y2)
            elif a == "type":
                ex.type(act["text"])
            elif a == "hotkey":
                ex.hotkey(act["keys"])
            elif a == "scroll":
                x, y = screen.to_screen(act["x"], act["y"], shot)
                ex.scroll(x, y, act.get("direction", "down"), int(act.get("amount", 3)))
            elif a == "wait":
                time.sleep(min(float(act.get("seconds", 1)), 10))
            else:
                raise ValueError(f"알 수 없는 행동: {a}")
            history.append(f"{step}. {a} {json.dumps({k: v for k, v in act.items() if k not in ('thought', 'risky')}, ensure_ascii=False)} - {act.get('thought', '')}")
        except Exception as e:
            history.append(f"{step}. {a} 실행 실패: {e}")

        time.sleep(config.SETTLE_SECONDS)

    print("최대 스텝 도달, 종료")

if __name__ == "__main__":
    main(" ".join(sys.argv[1:]) or input("목표> "))
```

### 4-7. grounding_test.py (마일스톤 1용)

```python
import sys
from PIL import ImageDraw
import screen, model

target = " ".join(sys.argv[1:]) or input("찾을 요소 설명 (예: 화면 왼쪽 위 '활동' 버튼)> ")
shot = screen.capture()
system = "너는 화면 스크린샷에서 UI 요소의 위치를 찾는다. JSON {\"x\":숫자,\"y\":숫자} 하나만 출력한다."
raw = model.ask(system, f"이미지 크기 {shot.w}x{shot.h}. 다음 요소의 중심 좌표: {target}", shot.b64)
print("모델 응답:", raw)
p = model.parse_action(raw)
img = shot.img.copy(); d = ImageDraw.Draw(img)
px, py = p["x"], p["y"]                                   # pixel 해석 (빨강)
nx, ny = p["x"] / 1000 * shot.w, p["y"] / 1000 * shot.h   # norm1000 해석 (파랑)
d.ellipse([px - 8, py - 8, px + 8, py + 8], outline="red", width=3)
d.ellipse([nx - 8, ny - 8, nx + 8, ny + 8], outline="blue", width=3)
img.save("grounding_result.png")
print("grounding_result.png 확인: 빨강=pixel 해석, 파랑=norm1000 해석")
```

### 4-8. a11y_dump.py와 som.py (마일스톤 5용, 개요)

목적: 좌표 정확도가 낮을 때 보완하는 "Set-of-Mark" 방식.
1. `a11y_dump.py`를 시스템 Python(`/usr/bin/python3`, 3.6)으로 실행해 현재 활성 창의 클릭 가능한 요소(버튼, 메뉴, 입력창, 체크박스, 탭, 링크 등)의 이름·역할·화면 좌표를 JSON으로 출력한다.
2. 메인 프로그램(3.11)은 이를 `subprocess`로 호출해 받는다.
3. `som.py`가 스크린샷 위에 각 요소의 박스와 번호를 그린다.
4. 모델에는 번호가 그려진 스크린샷 + "번호: 역할 '이름'" 목록을 함께 보낸다.
5. 모델은 `{"action":"click","mark":7}`처럼 번호로 지정한다. 프로그램은 7번 요소의 중심 좌표를 클릭한다.
6. 접근성 정보가 없는 앱에서는 기존 좌표 방식으로 자동 전환한다.

a11y_dump.py 기준 코드:

```python
# /usr/bin/python3 (3.6) 전용. 사전: sudo dnf install python3-pyatspi
import json, pyatspi

ROLES = {
    pyatspi.ROLE_PUSH_BUTTON, pyatspi.ROLE_TOGGLE_BUTTON, pyatspi.ROLE_CHECK_BOX,
    pyatspi.ROLE_RADIO_BUTTON, pyatspi.ROLE_MENU_ITEM, pyatspi.ROLE_MENU,
    pyatspi.ROLE_COMBO_BOX, pyatspi.ROLE_TEXT, pyatspi.ROLE_ENTRY,
    pyatspi.ROLE_PAGE_TAB, pyatspi.ROLE_LINK, pyatspi.ROLE_LIST_ITEM,
}
out = []

def walk(node, depth=0):
    if depth > 40 or len(out) >= 300:
        return
    try:
        if depth > 0 and not node.getState().contains(pyatspi.STATE_SHOWING):
            return
        if node.getRole() in ROLES:
            e = node.queryComponent().getExtents(pyatspi.DESKTOP_COORDS)
            if e.width > 0 and e.height > 0:
                out.append({"name": node.name, "role": node.getRoleName(),
                            "x": e.x, "y": e.y, "w": e.width, "h": e.height})
        for i in range(node.childCount):
            walk(node.getChildAtIndex(i), depth + 1)
    except Exception:
        pass

desktop = pyatspi.Registry.getDesktop(0)
for app in desktop:
    # 개선 과제: 활성(STATE_ACTIVE) 창을 가진 앱만 탐색하도록 좁히면 훨씬 빠름
    walk(app)
print(json.dumps(out, ensure_ascii=False))
```

사전 설정: `gsettings set org.gnome.desktop.interface toolkit-accessibility true` 후 재로그인.
좌표는 실제 화면 좌표(DESKTOP_COORDS)이므로, 스크린샷에 그릴 때는 `(x - mon_left) * scale`로 변환한다.

---

## 5. 안전장치 (필수)

1. 사용자 우선권: 에이전트가 둔 위치에서 사용자가 마우스를 움직이면 즉시 일시정지 (loop.py에 구현됨).
2. 즉시 중단: `touch /tmp/agent.stop` 또는 터미널에서 Ctrl+C.
3. 위험 행동 확인: 모델이 `risky: true`로 표시한 행동은 사용자 승인 후 실행. 추가로, 모델 표시와 무관하게 `delete`, `ctrl+shift+delete`, "삭제", "전송", "Send" 같은 키워드가 포함된 행동도 확인을 받도록 이중 검사를 추가한다.
4. 비밀번호·인증 정보 입력 금지 (프롬프트 규칙 + 코드에서 type 행동 내용 검사).
5. 최대 스텝 제한 (`MAX_STEPS`).
6. 전체 기록 저장: `runs/` 폴더에 스텝별 스크린샷과 모델 응답 저장 (감사·디버깅용).
7. 일반 사용자 권한으로 실행. root로 실행하지 않는다.
8. 처음에는 테스트 계정·테스트 데이터로만 시험한다.
9. 화면 캡처와 입력 주입 기능은 보안팀 승인 대상일 수 있다. 사용자에게 사전 승인 여부를 확인한다.

---

## 6. 마일스톤

### M0. 환경 점검
- 확인 명령:
  ```bash
  cat /etc/redhat-release
  echo $XDG_SESSION_TYPE          # x11 이어야 함. wayland면 로그아웃 후 'GNOME on Xorg' 선택
  echo $DISPLAY                   # 보통 :0 또는 :1
  python3.11 --version || sudo dnf install -y python3.11 python3.11-pip
  python3.11 -m venv ~/agent-venv && source ~/agent-venv/bin/activate
  pip install mss pillow python-xlib openai   # 사내 pip 미러 주소 필요할 수 있음
  which xclip xsel xdotool        # 없으면 EPEL 사용 가능 여부 확인
  curl -s $AGENT_BASE_URL/models  # 모델 서버 응답 확인
  ```
- SSH로 접속해서 실행할 경우: GUI에 로그인한 사용자와 같은 계정으로, `export DISPLAY=:0`과 `XAUTHORITY`를 설정해야 한다.
- 완료 기준: 위 명령이 모두 정상, 모델 목록에 GLM-5.3-Flash가 보임.

### M1. 화면 캡처 + 좌표 정확도 측정
- `screen.py`, `model.py`, `config.py`, `grounding_test.py` 작성.
- 서로 다른 UI 요소 8~10개(화면 네 모서리 근처 포함)로 `grounding_test.py` 실행.
- `grounding_result.png`에서 빨강(pixel)과 파랑(norm1000) 중 어느 쪽이 맞는지 판단해 `COORD_MODE` 결정.
- 완료 기준: 정답 원이 요소 위에 찍히는 비율 기록. 80% 이상이면 M2로, 낮으면 M2·M3 진행 후 M5를 우선 진행.

### M2. 입력 실행기 단독 테스트
- `actions.py` 작성. 모델 없이 직접 호출해 테스트:
  텍스트 편집기(gedit)를 열고 → 특정 좌표 클릭 → 영문 입력 → 한글 입력(클립보드) → `ctrl+a` → 스크롤.
- 완료 기준: 모든 행동이 기대대로 동작.

### M3. 에이전트 루프
- `prompts.py`, `loop.py` 작성.
- 쉬운 과제부터: "gedit를 열고 hello를 입력해", "파일 관리자에서 문서 폴더를 열어".
- 완료 기준: 쉬운 과제 3개 중 2개 이상 자동 완료. `runs/` 기록으로 실패 원인 분석.

### M4. 안전장치 강화
- 5장의 항목을 모두 구현하고 하나씩 시험 (마우스 움직여 일시정지, STOP 파일, 위험 행동 거부 등).
- 화면 안정화 개선: 고정 대기 대신 "연속 두 스크린샷이 같아질 때까지 최대 3초 대기".
- GNOME 애니메이션 끄기: `gsettings set org.gnome.desktop.interface enable-animations false`.
- 완료 기준: 모든 안전장치 동작 확인.

### M5. Set-of-Mark (정확도 향상)
- `a11y_dump.py`, `som.py` 작성 및 프롬프트·루프에 `mark` 행동 추가.
- 완료 기준: M3 과제 + 더 어려운 과제(설정 창 탐색, 메뉴 깊이 3단계)에서 성공률 향상 확인.

### M6. 선택 과제 (기본 기능 안정화 이후)
- 음성 입력: 사내에 Whisper 등 음성 인식 모델이 있으면 연결.
- 화면 오버레이: 현재 에이전트가 무엇을 하는지 화면 구석에 표시.
- 속도 개선: 해상도 조정, 변화 없는 화면은 재전송 생략, 응답 스트리밍.

---

## 7. 시작 전에 사용자에게 확인할 질문

1. 모델 서버 주소(base URL), API 키 필요 여부, 서빙에 등록된 모델 이름은?
2. 서빙 엔진은 무엇인가? (vLLM / SGLang / 기타) thinking(추론 과정 출력) 모드가 켜져 있는가, 끌 수 있는가?
3. 이미지 크기 제한이 있는가? 이미지 1장 포함 요청의 평균 응답 시간은?
4. 화면 해상도와 모니터 개수는? 디스플레이 배율(HiDPI)을 쓰는가?
5. 사내 pip 미러와 EPEL 저장소를 쓸 수 있는가? sudo 권한이 있는가?
6. 에이전트를 GUI 앞에서 직접 실행하는가, SSH로 실행하는가?
7. 에이전트에게 시킬 대표 업무 3가지는? (테스트 과제 설계에 사용)
8. 보안팀 승인 여부.

---

## 8. 알려진 함정

- Wayland 세션이면 스크린샷이 검게 나오거나 입력이 무시된다 → Xorg 세션 사용.
- 에이전트를 실행한 터미널 창이 스크린샷에 찍혀 모델이 혼동할 수 있다 → 터미널을 다른 작업 공간에 두거나 최소화.
- 화면 잠금·화면 보호기가 켜지면 루프가 무의미하게 돈다 → 실행 중 잠금 해제 상태 유지.
- 한글 입력기가 한글 모드면 영문 입력이 깨진다 → 영문 모드 유지 또는 클립보드 입력으로 통일.
- 멀티 모니터: `mss.monitors[1]`은 주 모니터만 찍는다. 대화상자가 다른 모니터에 뜨면 모델이 못 본다.
- 모델이 JSON 앞뒤에 설명이나 추론 과정을 붙일 수 있다 → 파싱 함수가 처리하지만, 가능하면 서버에서 thinking을 끈다.
- 좌표가 일관되게 한쪽으로 치우치면 배율·모니터 시작점 계산 오류일 가능성이 크다 → `runs/`의 스크린샷에 클릭 지점을 그려 확인.
