# Spotlight Han

繁體中文 · [English](README.en.md)

<img src="Assets/SpotlightHan.png" alt="Spotlight Han app icon" width="112" />

**用你習慣的中文，找到 Mac 裡的 App、影片和文件。**

繁體、簡體混在一起，也能一起搜。檔名與影片搜尋使用自己的本機索引，讓你清楚知道哪些資料夾已納入搜尋。

An open-source macOS Spotlight alternative with Traditional/Simplified Chinese search and independent local filename indexing.

[![macOS checks](https://github.com/Enoooch0921/Spotlight-Han/actions/workflows/ci.yml/badge.svg)](https://github.com/Enoooch0921/Spotlight-Han/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**[下載 v1.2.0 安裝檔（DMG）](https://github.com/Enoooch0921/Spotlight-Han/releases/download/v1.2.0/Spotlight-Han-1.2.0-macOS-arm64.dmg)** · [ZIP](https://github.com/Enoooch0921/Spotlight-Han/releases/download/v1.2.0/Spotlight-Han-1.2.0-macOS-arm64.zip) · [更新內容](https://github.com/Enoooch0921/Spotlight-Han/releases/tag/v1.2.0) · [安裝說明](docs/install.zh-Hant.md) · [使用手冊](docs/guide.zh-Hant.md) · [回報問題](https://github.com/Enoooch0921/Spotlight-Han/issues)

Apple Silicon · macOS 14 以上 · Developer ID 簽章 · Apple 公證

## v1.2.0 有什麼新功能？

- **用一句話找檔案。** 試著輸入 `上個月修改的 Word 文件`，再點搜尋條件調整日期或檔案類型。
- **看見命中的位置。** 用雙欄預覽查看 PDF 頁碼、簡報備忘稿或字幕時間碼。影片和字幕同名時，可從命中處播放。
- **直接處理搜尋結果。** 按 **⌘K** 開啟操作選單，複製路徑、加入收藏或設定常用別名。

## 明明就在電腦裡，為什麼搜不到？

檔案叫「会议记录.docx」，你輸入「會議記錄」。Word 裡寫的是「台北出差」，你想直接找到提到它的那一段。要播影片時，知道檔名，搜尋結果卻遲遲找不到它。

遇到這些情況，我們常常得換一種字形、再試一次，甚至打開資料夾一層一層找。

**Spotlight Han 從這些日常搜尋失敗開始：讓繁簡互搜、搜尋範圍與檔案分類變得更直接。**

| 你遇到的情況 | 在 Han 裡怎麼找 |
| --- | --- |
| 檔案使用簡體名稱，平常習慣打繁體 | 輸入 `會議記錄`，比對名稱為 `会议记录.docx` 的文件。 |
| 資料夾裡的檔名繁簡混用 | `教會活動`、`教会活动` 都能比對對應字形的檔名，原檔名保持原樣。 |
| Word 用簡體寫，記得的關鍵字是繁體 | 在「全部」搜尋 `教會活動`，比對已索引文件內文中的 `教会活动`；也可加入資料夾補強直接擷取。 |
| 急著找影片，結果混著其他檔案 | 切到「影片」，在已選資料夾的本機檔名清單中搜尋。 |

v1.2 也會找「影片／視頻」「隨身碟／U盤」等用詞，標示同義詞、疑似錯字和同音字。到「設定 → 搜尋與快捷鍵」新增自己的雙向詞組。

## 為什麼試試 Spotlight Han？

- **少猜一次字形。** App、檔名與支援的文件內容採用繁簡比對，保留原始名稱與文字。
- **找檔案有自己的索引。** 檔名與影片搜尋獨立建立本機清單；選擇搜尋範圍後，不依賴 Spotlight 的檔名索引。
- **命中的字看得見。** 標題及內容摘要凸顯繁簡命中的字，長文摘要會定位到關鍵字附近；選取檔案按空白鍵預覽，PDF 可跳到命中頁並標示文字。短篇文字檔和字幕也會捲到第一個標示位置。
- **掃描檔也能找文字。** 選好資料夾後，以 Apple Vision 在本機辨識圖片及掃描 PDF，保留片段與頁碼；不用上傳文件。
- **搜尋範圍看得見。** 自己選擇資料夾、查看索引狀態，也能手動更新清單。
- **本機搜尋、開源可檢閱。** 搜尋資料在本機處理；沒有自建搜尋伺服器、分析追蹤或自動上傳查詢。

這些特色最適合繁簡資料混用，或經常在 Mac 上找影片、教材、工作文件的人。

## 同一個搜尋框，也能處理日常小事

| 想做什麼 | 試著輸入 |
| --- | --- |
| 計算 | `(1200+300)*0.9` |
| 單位換算 | `5 km to m` |
| 開啟系統設定子頁 | `隱私安全性`、`wifi`、`蓝牙` 或 `Bluetooth`。 |
| 直接用國名換算 | `3000NT=馬來西亞`、`3000nt 马来`、`3000NT=Malaysia`。 |
| 台幣換人民幣 | `3000tb rmb` |
| 同時看多個幣別 | `3000tb`，預設顯示 CNY、USD、JPY，可在設定更改。 |
| 新增系統行事曆 | `cal`＋Tab → `明天下午3點到4點開會` → Return 預覽 → 確認建立。 |
| 新增系統提醒事項 | `提醒`＋Tab → `30分鐘後喝水` → Return 預覽 → 確認建立。 |
| 設定 Apple 時鐘鬧鐘 | `設定30分鐘後的鬧鐘`，首次需加入內附捷徑。 |

行程預覽可調整標題、日期、開始／結束時間、全天與提前通知。在 Han 設定選擇預設行事曆（例如「大拇指」），每次確認預覽仍能改到其他可寫入的行事曆（例如「大腳趾」），只影響當次新增。

自然語言日期使用內附 [Chrono](https://github.com/wanasit/chrono) 加上 Han 的中文補強，透過 JavaScriptCore 在本機處理；使用 App 不需 Node.js、API Key 或下載模型。v1.1.0 支援每天／每週／每月重複與民國日期，先預覽、確認後才建立。另新增台灣單位換算、Apple Vision 圖片／掃描 PDF 背景 OCR 與空白鍵命中預覽，詳見[新版功能說明](docs/guide.zh-Hant.md#110-新增功能)。未支援或無法完整辨識的規則會提示調整。

行事曆搜尋預設依時間排序：進行中／即將到來的行程在前，過去行程由近到遠，也能切換日期新到舊或舊到新。已授權來源會背景更新：行事曆／提醒事項每 5 分鐘及系統變更後重讀，其他來源與文件索引每 15 分鐘更新。來源狀態會標示上次完整更新、失敗、部分資料與舊副本；權限失效時暫停並提示，不在背景要求授權。

也支援經授權搜尋備忘錄、聯絡人、行事曆、提醒事項與 Mail，以及選擇啟用的剪貼板記錄。可在搜尋結果下方顯示 Apple 本機翻譯，來源及目標語言可自訂。

匯率使用免費每日參考資料，畫面標示時間與來源；本機翻譯需 macOS 15 以上並先準備 Apple 語言模型。私人資料來源與建立指令需個別設定及系統授權。詳見[完整功能與限制](docs/guide.zh-Hant.md#功能)。

### 不想打字時，也能直接找 App

按 **⌘1** 或右側 App 圖示，直接看圖示／列表。預設列出全部、按名稱排列；左側直接選分類，也能新增自己的分類，把 App 拖過去整理。所有分類可以拖動排序，自訂分類可換圖示、重新命名或刪除；右鍵也能釘選或改分類。也提供 Waves、iZotope、影音製作與 Office 等建議分類。Han 會在本機記住安排，不會搬動系統裡的 App。

有新版時，Han 會在面板與選單列提示；可直接下載 DMG。設定中可關閉每日檢查或選擇是否接收測試版。

中文名稱可用完整拼音與注音；App 另支援首字母：拼音首字母 `jsj`／注音首符號 `ㄐㄙㄐ` 找計算機，`zdj` 找終端機；檔名和個人資料標題不自動套用首字母，結果右鍵仍可自訂搜尋縮寫。

搜尋 `logicpro` 也能找到 **Logic Pro**，`fcp`／`fcpx` 可找到 **Final Cut Pro**；另內建 `ps`、`ai`、`ae`、`pr`、`vscode`、`ppt` 等常見縮寫。新增本機搜尋習慣：重複開啟的同詞結果優先，App、備忘錄與檔案共同排序；設定可關閉或清除，原始搜尋文字與內容不保存、不上傳。

「全部」直接搜尋 Han 自建的 **Word／PDF／PowerPoint／Excel 全文索引**。先選擇文件資料夾，索引保存在本機、重啟可沿用，背景只重新擷取有變動的文件。可顯示命中摘要與逐檔失敗原因。Spotlight 全機文件結果改為可選補充，預設關閉。

檔案搜尋結果會顯示檔案系統的建立日期與時間；無法讀取時明確標示。日期在背景按需讀取；可切換相關度、建立日期新到舊／舊到新，並記住排序偏好。

## 開始使用

首次開啟提供可略過、可重新查看的 App 內引導。v1.1.0 提供六步引導，並可切換 App 拼音與注音範例，涵蓋操作範例、快捷鍵與接續、檔案及全文範圍、個人資料來源、日常工具及真實設定摘要。

**安裝與更新**　打開 DMG，把 Spotlight Han 拖到「應用程式」。從舊版更新時，請先在選單列結束 Han。第一次從舊簽章升級，macOS 可能要求重新授權。按 **Control + Option + Space** 叫出搜尋框。

- 第一次開啟「應用程式」時，面板先展開，App 網格和分類側欄接著載入。載入中仍可搜尋或切換分類。
- 在「應用程式」按 ↓ 進入網格，長按方向鍵移動。用右上角的「圖示」和「列表」按鈕切換顯示方式，會保留選取的 App。
- 再按一次「應用程式」或「檔名」可收回四個按鈕，點外面會隱藏搜尋框。視窗會在滑鼠所在的螢幕開啟。搜尋列空白時，從「應用程式」切到「檔名」再切回，會保留先前選取的 App 和捲動位置。收回四個按鈕後隱藏搜尋框，三秒內重開仍可沿用網格。
- 連續輸入或刪字時，上一筆搜尋會取消。檔案排序和預覽按鈕會短暫保留位置，舊結果無法再被點開或拖走。結果還在展開時就能清空或換分類，視窗會停在新分類的高度，搜尋框可繼續輸入。
- 試搜「今年三月的教會簡報」或「超過 1GB 的影片」。點標籤改條件，按 × 移除。
- 選取檔案按 **⌘K** 可複製命中段落、加入收藏、設定別名或檢查索引。按側欄按鈕開啟雙欄預覽。
- 在已選的全文範圍內搜尋 Word 段落、投影片和備忘稿、Excel 儲存格、SRT／VTT 字幕。點播放按鈕可從字幕命中時間開啟同名影片。

[使用說明](docs/guide.zh-Hant.md) · [v1.2 更新內容](docs/releases/v1.2.0.md) · [測試及限制](docs/validation/README.md)

[下載 SHA-256 校驗檔](https://github.com/Enoooch0921/Spotlight-Han/releases/download/v1.2.0/SHA256SUMS.txt) · [簽章與發行流程](docs/distribution.md)

## 從原始碼建置

若要自行從原始碼建置，需要包含 macOS 26 SDK 的 Xcode／Command Line Tools，以及 Swift 5.9 以上：

```sh
git clone https://github.com/Enoooch0921/Spotlight-Han.git
cd Spotlight-Han
./script/build_and_run.sh
```

1. 腳本會建置並開啟 `outputs/Spotlight Han.app`。
2. 用 `Control + Option + Space` 叫出／收起 Han；在設定可錄製自己的快捷鍵。
3. 按「選擇搜尋資料夾…」，加入下載、影片、文件等實際想搜尋的位置，等待首次掃描完成。
4. 輸入關鍵字；用 `↑ / ↓` 選擇、`Return` 開啟、`Escape` 收起。

介面語言可選跟隨系統、繁體中文、简体中文或 English；翻譯另外設定來源及目標語言。一般設定提供登入時自動啟動；搜尋／索引會顯示目前處理狀態。

想改用 **⌘Space**：在 Han 設定按「開啟 Spotlight 快捷鍵開關」，自行關閉原生 Spotlight 的組合鍵，再回 Han 按「使用 ⌘Space」。Han 會檢查系統快捷鍵衝突；無法註冊時保留原本的組合。其他 App 的衝突仍以系統是否允許註冊為準。從其他 App 叫出 Han 後，按相同快捷鍵或 Esc 收起會交回原本的輸入焦點。

## 使用前，先了解這幾件事

- **目前功能仍有範圍。** 這是獨立的開源啟動器，現階段尚未達到 Spotlight 完整功能對等。
- **檔名清單需要首次掃描。** 已選範圍在啟動及叫出面板時按間隔更新，也可手動更新；目前尚非即時檔案監看。
- **全文搜尋有指定範圍。** 加入資料夾後可直接讀取支援的 Word、文字 PDF、PPTX、XLSX 與純文字；未加入資料夾的文件不在 Han 索引範圍；可另外開啟 Spotlight 補充。圖片與掃描 PDF 使用 Apple Vision 背景 OCR，顯示命中片段與頁碼；預設接電時逐頁辨識，使用中降速、閒置加快，低耗電或升溫先等待。Logic Pro／Final Cut Pro 開啟與音訊活動會暫停背景 OCR；這是資源避讓，尚無真實剪輯／錄音工作負載的耗電比較數據。
- **授權由 macOS 管理。** 已選資料夾會保存存取書籤；系統撤銷權限或開發版重新簽章後，仍可能需要再次授權。

[使用、權限與隱私說明](docs/guide.zh-Hant.md) · [開發檢查](docs/guide.zh-Hant.md#建置) · [待完成項目](docs/guide.zh-Hant.md#待完成的功能對等)

## 一起讓中文搜尋更好用

如果你也遇過「明明有檔案，換個字形卻找不到」，歡迎[分享可重現的例子](https://github.com/Enoooch0921/Spotlight-Han/issues)。你的回饋能幫助我們找出真正需要改善的搜尋情境。

回報時附上 macOS／Han 版本、輸入的關鍵字、預期結果與實際結果即可。請用自製測試檔案，避免公開私人文件、備忘錄或檔名快取。也歡迎提交 Pull Request，或給專案一顆 Star 方便追蹤進度。

[第三方授權與日期解析建置](THIRD_PARTY_NOTICES.md) · [解析器重建方式](tools/date-parser/README.md)

MIT License · Copyright 2026 Enoooch0921.

Spotlight Han 是獨立開源專案，與 Apple 無關；Apple 與 Spotlight 的名稱及商標屬於各自權利人。
