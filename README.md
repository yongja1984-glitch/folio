# Folio

아이폰·아이패드용 HTML 뷰어 (iOS·iPadOS 17 이상)

## 웹 버전

`docs/` 폴더가 웹 버전입니다. 설치 없이 사파리에서 열고 홈 화면에 추가해 씁니다.
고른 HTML은 그 기기 안에만 저장되고 서버로 보내지 않습니다.

## 앱 빌드

1. 이 폴더의 내용을 GitHub 저장소에 올립니다. 숨김 폴더 `.github`도 포함해야 합니다.
2. 저장소의 **Actions › IPA 빌드 › Run workflow**를 누릅니다. 올리기만 해서는 빌드되지 않습니다.
3. 끝나면 **Releases**에 `Folio.ipa`가 올라옵니다. Sideloadly로 설치합니다.

빌드가 실패하면 실행 화면의 요약에 오류 줄만 모아서 보여 줍니다.

## 구조

| 파일 | 역할 |
|---|---|
| `Sources/Library.swift` | 저장 위치, 읽기 기록, 즐겨찾기, 가져오기 |
| `Sources/FileScanner.swift` | 폴더 목록, 검색용 탐색, 여는 파일 준비 |
| `Sources/HomeView.swift` | 홈 (이어 보기, 최근, 즐겨찾기) |
| `Sources/FilesView.swift` | 파일, 폴더, 검색 |
| `Sources/ViewerScreen.swift` | 뷰어 화면 |
| `Sources/PageModel.swift` | 웹뷰 동작 (표지, 이어 보기, 내려받기, PDF) |
| `Resources/fit.js` | PC용 HTML 화면 맞춤 |
| `project.yml` | 앱 이름, 버전, 파일 형식 등록 |

앱 이름은 `project.yml`의 `CFBundleDisplayName`에서 바꿉니다.
