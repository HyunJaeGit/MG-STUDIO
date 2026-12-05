# 말글 스튜디오 라이선스 안내

## 한눈에 보기

- **앱 자체:** `Copyright (c) 2026 Fatking (팻킹). All rights reserved.` 별도 고지가 없는 프로젝트 코드·브랜드·자체 에셋은 팻킹의 저작물입니다.
- **상업적 이용:** 아래 표의 MIT, Apache-2.0, BSD-3-Clause 구성요소는 각 조건을 지키면 상업적 이용·배포가 가능합니다. 이들 라이선스 자체에 사용료나 매출 로열티는 없습니다.
- **고지 의무:** 앱을 배포할 때 해당 구성요소의 저작권 및 라이선스 전문, 면책 문구 등 각 라이선스가 요구하는 고지를 배포물에 포함해야 합니다. Apache-2.0은 원본 배포물에 NOTICE가 있으면 그 고지도 보존해야 합니다.
- **현재 상태:** 개발용 프로토타입에는 Python·모델 캐시가 있으나 저장소나 독립 설치 파일에 포함하지 않았습니다. 아래 목록은 현재 개발 환경과 앱 코드에서 확인한 항목이며, 최종 배포 패키지의 전체 의존성 검토를 대신하지 않습니다.

## 앱 및 엔진

| 항목 | 사용 위치·용도 | 라이선스와 상업 이용 | 배포 시 조치 |
|---|---|---|---|
| 말글 스튜디오 자체 코드·브랜드·에셋 | 앱 UI와 프로젝트 고유 자료 | All rights reserved | 제3자 항목과 구분해 표시 |
| Godot Engine 4.7.2 | 앱 실행 엔진 및 내장 오디오 효과 | MIT(Expat), 상업 이용 가능 | Godot 배포물의 저작권·MIT 및 `COPYRIGHT.txt`의 제3자 고지 동봉 |

Godot MIT(Expat) 고지는 다음과 같습니다.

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

Godot also carries notices for third-party code. In particular, the built-in pitch-shift effect has its own entries in Godot's `COPYRIGHT.txt`; include the export's notices rather than relying only on the short MIT summary above. [Godot license](https://godotengine.org/license/) · [Godot license compliance guide](https://docs.godotengine.org/en/stable/about/complying_with_licenses.html)

## 음성 인식 및 오디오 구성요소

다음 구성요소는 현재 개발용 worker 또는 그 의존성에서 확인했습니다. 상업적 사용 가능 여부는 **코드·모델의 개별 라이선스 기준**이며, 파일을 앱에 실제 동봉할 때에는 그 파일에 포함된 하위 라이브러리도 확인해야 합니다.

| 구성요소 | 개발 환경에서 확인한 버전 | 용도 | 라이선스·상업 이용 | 현재 배포 판단 |
|---|---:|---|---|---|
| faster-whisper | 1.2.1 | 한국어 음성 인식 worker | MIT · 상업 이용 가능, 저작권·라이선스 고지 필요 | 개발용. 최종 패키지 포함 시 고지 동봉 |
| CTranslate2 | 4.9.2 | faster-whisper 추론 런타임 | MIT · 상업 이용 가능, 저작권·라이선스 고지 필요 | 개발용 의존성. 최종 패키지 목록 재확인 |
| Tokenizers | 0.23.3 | faster-whisper 전사 처리 의존성 | Apache-2.0 · 상업 이용 가능, 라이선스 전문과 해당 NOTICE 고지 보존 | 개발용 의존성. MIT 전용은 아니지만 상업 사용은 허용 |
| NumPy | 1.26.4 | 자체 오디오/DSP 계산 | BSD-3-Clause · 상업 이용 가능, 저작권·조건·면책 문구 필요 | Python wheel의 OpenBLAS 등 번들 바이너리 고지도 함께 확인 |
| PyAV (`av`) | 19.0.2 | WAV 디코딩 및 16 kHz 오디오 변환 | PyAV 소스는 BSD-3-Clause. 배포 휠은 FFmpeg 바이너리를 포함할 수 있어 휠·코덱별 조건 확인 필요 | **미확정.** 정확한 Windows 바이너리의 FFmpeg/x264/x265 고지·재배포 조건 확인 전 최종 앱에 포함하지 않음 |
| Systran `faster-whisper-base` 모델 | 개발 PC의 로컬 캐시 | 임시 한국어 인식 기준선의 모델 가중치 | 모델 카드에 MIT로 표시 · 해당 조건상 상업 이용 가능 | 모델 파일은 저장소·앱 배포물에 포함하지 않음. 배포한다면 가중치의 출처·라이선스도 함께 표시 |

### 특히 확인이 필요한 PyAV/FFmpeg 항목

PyAV의 Python 바인딩 라이선스만 확인해서는 PyAV 휠에 들어 있는 FFmpeg 구성요소의 라이선스까지 확정할 수 없습니다. upstream 문서는 Windows용 PyPI 휠에 FFmpeg가 포함된다고 설명합니다. 2026년 PyAV 저장소의 휠 관련 논의도 PyAV 소스의 BSD 조건과 바이너리 휠에 포함된 코덱의 조건을 따로 확인해야 한다고 안내합니다. 현재 개발 환경의 `av 19.0.2`를 상업 앱에 그대로 묶어도 된다고 아직 판정하지 않았습니다. [PyAV 설치 안내](https://github.com/PyAV-Org/PyAV/blob/master/docs/overview/installation.rst) · [PyAV 휠 라이선스 논의](https://github.com/PyAV-Org/PyAV/issues/2270)

따라서 **faster-whisper·CTranslate2·Tokenizers·NumPy·모델의 라이선스는 고지 조건을 지키면 상업 기능으로 사용할 수 있지만, 현재 Python 오디오 런타임을 포함한 완성 배포물 전체는 아직 상업 배포 검토가 끝나지 않았습니다.** 최종 패키지에서는 PyAV/FFmpeg를 확인된 빌드로 교체·구성하거나, 해당 부분을 다른 방식으로 제공하는 결정을 별도 기록해야 합니다.

## 라이선스별 배포 체크

- **MIT:** 원 저작권 및 라이선스·면책 문구를 배포물에 보존합니다.
- **Apache-2.0:** 라이선스 전문을 포함하고, 수정한 파일이 있으면 수정 사실을 표시합니다. 원본에 NOTICE가 포함돼 있으면 적용되는 고지도 보존합니다. 상표 사용권은 별도로 부여되지 않습니다.
- **BSD-3-Clause:** 저작권, 조건, 면책 문구를 소스 배포 시 유지하고, 바이너리 배포 시 문서 또는 동봉 자료에 재현합니다. 저작자·기여자의 이름을 허가 없이 제품 홍보에 사용하지 않습니다.
- **모델·데이터:** 코드 라이선스와 별도입니다. 모델 카드, 가중치, 학습 데이터의 조건을 따로 기록하고 데이터의 상업 학습·배포 권리까지 확인합니다.
- **유료 여부:** 현재 표에 든 라이선스는 그 라이선스 자체로 별도 사용료를 요구하지 않습니다. 다만 다른 빌드나 서비스, 코덱의 개별 계약 조건은 별개입니다.

## 참고 링크

- [Godot Engine — MIT(Expat)](https://godotengine.org/license/)
- [faster-whisper — MIT](https://github.com/SYSTRAN/faster-whisper/blob/master/LICENSE)
- [CTranslate2 — MIT](https://github.com/OpenNMT/CTranslate2/blob/master/LICENSE)
- [Hugging Face Tokenizers — Apache-2.0](https://github.com/huggingface/tokenizers/blob/main/LICENSE)
- [NumPy — BSD-3-Clause 및 배포 라이선스 정보](https://github.com/numpy/numpy/blob/main/LICENSE.txt)
- [PyAV — 소스 라이선스](https://github.com/PyAV-Org/PyAV/blob/master/LICENSE.txt)
- [Systran faster-whisper-base — 모델 카드 및 모델 라이선스](https://huggingface.co/Systran/faster-whisper-base)

## 이력 및 제작자

- 개발 시작일: 2026-12-05
- 배포일: 미배포
- 제작자: 팻킹 (Fatking)
- 문의: fatking25@kakao.com
- 저장소: [HyunJaeGit/MG-STUDIO](https://github.com/HyunJaeGit/MG-STUDIO)
- 실명은 공개 제작자 정보에 포함하지 않습니다.
