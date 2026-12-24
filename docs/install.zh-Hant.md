# Spotlight Han 1.2.1 安裝說明

[Spotlight Han v1.2.1](https://github.com/Enoooch0921/Spotlight-Han/releases/tag/v1.2.1) 適用於 Apple Silicon Mac，最低系統版本為 macOS 14。已在 macOS 26.6.1 實測。此版本未提供 Intel 安裝檔。

## 下載與驗證

- [下載 DMG](https://github.com/Enoooch0921/Spotlight-Han/releases/download/v1.2.1/Spotlight-Han-1.2.1-macOS-arm64.dmg) 或 [下載 ZIP](https://github.com/Enoooch0921/Spotlight-Han/releases/download/v1.2.1/Spotlight-Han-1.2.1-macOS-arm64.zip)。App 與 DMG 均以 Developer ID Application 簽章並通過 Apple 公證，ZIP 內的 App 已附加公證票證。
- 如需核對下載，將 [SHA256SUMS.txt](https://github.com/Enoooch0921/Spotlight-Han/releases/download/v1.2.1/SHA256SUMS.txt) 和安裝檔放在同一個資料夾。從該資料夾開啟「終端機」，執行以下指令。若使用 ZIP，將檔名結尾改成 `.zip`。

```sh
shasum -a 256 Spotlight-Han-1.2.1-macOS-arm64.dmg
```

請比對輸出與校驗檔中相同檔名的那一行。若不一致，請勿安裝，請從發行頁重新下載。

## 首次使用

1. 開啟 DMG，將 `Spotlight Han.app` 拖到同一視窗的 `Applications`；或解壓縮 ZIP 後放到「應用程式」。
2. 系統允許開啟後，全新使用者會看到六步引導，包含搜尋示範、快捷鍵與接續（預設3分鐘）、搜尋範圍、資料來源、日常工具及設定摘要；也能稍後設定。
3. 預設以 `Control + Option + Space` 叫出或收起搜尋。在引導或設定選擇檔名及文件內文資料夾，等待首次索引完成。
4. 輸入繁體或簡體關鍵字。`↑ / ↓` 選擇，`Return` 開啟，`Escape` 收起。
5. 若想改用 `⌘Space`，到 Han 設定開啟系統 Spotlight 快捷鍵頁，自行關閉原生組合鍵，再回 Han 選擇「使用 ⌘Space」。

備忘錄、聯絡人、行事曆、提醒事項、Mail 與捷徑需在設定連接並依系統提示授權。資料夾會保存存取書籤；系統撤銷權限或開發版簽章變動後，可能需要重新授權。

若先前行事曆一直顯示「尚未完成授權」，請在「設定 → 資料來源」按行事曆旁的「連接」，再於 macOS 提示中允許完整取用。若顯示「等待讀取」，請等前一個來源完成。行事曆顯示「已更新」後，就能搜尋前後各一年的行程。

若更新後有多個來源待授權，在搜尋浮窗或「設定 → 資料來源」按「一次連接 N 個來源」。依序回答 macOS 提示後會回到原來的畫面，搜尋詞與分類會保留。有效的授權會直接沿用。備忘錄會顯示讀取數量，可先搜尋已載入內容；若等待太久，可按「停止連接」。系統授權視窗仍需由你自行選擇或關閉。啟動時不會主動重新要求已失效的權限。無法恢復的資料夾書籤與原有搜尋範圍會保留，設定會提示重新選擇相同資料夾。

系統詢問授權期間，Dock 可能暫時顯示 Han 圖示。回答完這批提示後，Han 會回到選單列模式。

Apple 時鐘鬧鐘需要一次加入內附的 `Spotlight-Han-System-Clock` 捷徑。翻譯需 macOS 15 以上並準備 Apple 語言模型。匯率為免費每日參考資料，並非即時行情。

## 更新與回報

更新時先從 Han 選單結束 App，再以新版本取代舊 App。Han 可提醒及下載新版，但由你安裝。已保存的來源選擇與設定會保留；從舊版升級至 Developer ID 簽章時，macOS 可能要求重新授權。

歡迎到 [Issues](https://github.com/Enoooch0921/Spotlight-Han/issues)回報 macOS／Han 版本、搜尋關鍵字、預期與實際結果。請以自製測試資料重現，避免公開私人檔案、備忘錄或檔名快取。

[完整使用與隱私說明](https://github.com/Enoooch0921/Spotlight-Han/blob/main/docs/guide.zh-Hant.md) · [MIT License](https://github.com/Enoooch0921/Spotlight-Han/blob/main/LICENSE)
