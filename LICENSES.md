# 말글 스튜디오 — 저작권 및 라이선스 고지

## 제품 자체

앱 소스 코드와 팻킹/말글 스튜디오 브랜드 및 프로젝트 자체 에셋은 별도 표시가 없는 한 다음 저작권 고지로 제공됩니다.

`Copyright (c) 2026 Fatking (팻킹). All rights reserved.`

이 프로젝트 자체 항목에는 오픈소스 재사용 라이선스를 부여하지 않습니다. 아래 제3자 구성요소는 각자의 라이선스가 따로 적용됩니다. 이 표는 현재 PC 개발 프로토타입 기준이며, 배포 패키지에 실제 포함되는 파일을 확정한 뒤 다시 검토해야 합니다.

## Godot Engine

말글 스튜디오는 Godot Engine 4.7.2를 사용합니다. Godot Engine은 MIT(Expat) License로 배포됩니다.

```text
This game uses Godot Engine, available under the following license:

Copyright (c) 2014-present Godot Engine contributors.
Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

Godot 빌드 및 PitchShift 포함 엔진 코드에는 별도 제3자 저작권/조건이 포함될 수 있습니다. 실제 export 대상의 `COPYRIGHT.txt`와 번들 고지를 함께 제공해야 합니다.

## 개발용 음성 구성요소

현재 저장소의 개발 프로토타입에서 사용하거나 참조하는 구성요소입니다. 이 목록은 최종 배포 허가를 보증하지 않습니다.

| 구성요소 | 현재 용도 | 라이선스/배포 상태 |
|---|---|---|
| faster-whisper 1.2.1 | 로컬 시험용 한국어 음성 인식 | MIT, 개발 비교 기준선 |
| CTranslate2 | faster-whisper 추론 런타임 | MIT, 최종 번들 여부 미정 |
| Tokenizers | 전사기 의존성 | Apache-2.0, 최종 번들 여부 미정 |
| NumPy 1.26.4 | 자체 DSP/특징 처리 개발 의존성 | BSD-3-Clause, wheel 포함 고지 재검토 필요 |
| faster-whisper-base 가중치 | 개발 PC 캐시 모델 | 앱/저장소에 포함하지 않음; 실제 배포 전 모델 카드와 가중치 권리 별도 확인 |
| RVC WebUI 실험 저장소 | `vendor/` 참조 코드 | 주 앱 실행 흐름에 포함되지 않음; 해당 폴더를 배포하면 동봉된 라이선스와 제3자 고지 검토 필요 |

개발용 Python 가상환경은 현 PC 프로토타입 실행용이며, 현재 독립 배포물에 포함하지 않습니다. Python 런타임/패키지를 번들하는 경우 해당 버전과 모든 종속물의 라이선스 파일을 다시 수집해야 합니다.

## 프로젝트 이력 및 제작자

- 개발 시작일: 2026-12-05 (현재 프로젝트에서 확인 가능한 최초 개발 기록 기준)
- 배포일: 미배포
- 제작자 표시: 팻킹 (Fatking)
- 문의: fatking25@kakao.com
- GitHub: 공개 저장소 주소 미등록
- 실명은 공개 제작자 정보에 포함하지 않습니다.
