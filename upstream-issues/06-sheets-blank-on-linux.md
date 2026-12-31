<!--
repo: pblsketch/ieumoffice
title: [Sheets][Linux][0.14.5] 엑셀 파일을 열거나 새로 만들면 빈 화면만 나옴 (preload에서 getSystemMemoryInfo 예외)
-->
**증상**

Linux에서 0.14.5로 `.xlsx`를 열거나 새 스프레드시트를 만들면 탭이 하얗게 비어 있습니다. 오류 창은 뜨지 않습니다. 다른 편집기(문서, HWP, PDF)는 정상입니다.

`--enable-logging=stderr`로 띄우면 다음이 나옵니다.

```
Unable to load preload script: …/resources/modules/sheets/preload/index.js
Error: Unable to retrieve system memory information
Uncaught TypeError: Cannot read properties of undefined (reading 'getAiSettings')
Uncaught TypeError: Cannot read properties of undefined (reading 'onLanguageChanged')
```

**원인**

a2a088cc6부터 `apps/sheets/src/preload/index.ts`가 로드될 때 `process.getSystemMemoryInfo().total`을 바로 부릅니다. Linux에서 이 함수는 `/proc/meminfo`를 읽는데, Sheets 뷰는 `sandbox: true`라서 렌더러가 그 파일을 읽지 못하고 예외가 납니다. preload가 거기서 멈춰 `window.desktopApi`가 만들어지지 않습니다. 단위 테스트는 `getSystemMemoryInfo`를 가짜로 넣기 때문에 드러나지 않습니다. 현재 `main`에도 같은 코드가 있습니다.

`--no-sandbox`로 띄우면 같은 파일이 정상으로 열립니다.

**확인한 환경**

- NixOS x86_64, 커널 7.4.0, X11
- 공식 `ieumoffice_0.14.5_amd64.deb`를 Nix로 다시 묶은 것(Electron 43.8.10)과 bfc9f40 소스 빌드(Electron 43.10.1). 둘 다 사용자 네임스페이스 샌드박스를 씁니다. deb를 Debian/Ubuntu에 그대로 설치한 경우는 확인하지 못했습니다.

**고친 방법**

메인 프로세스가 `os.totalmem()`을 `additionalArguments`로 넘기고, preload는 `getSystemMemoryInfo()`가 실패하면 그 값을 씁니다. 두 빌드 모두 열기, 새로 만들기, 저장이 됩니다.

패치(테스트 포함): https://github.com/erdosxx/ieumoffice_nix/blob/master/patches/0001-sheets-preload-system-memory-linux.patch

원하시면 PR로 올리겠습니다.
