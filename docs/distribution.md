# Spotlight Han 直接發行

## v1.2.1 發行狀態

本機目標為 macOS 14 以上、Apple Silicon、1.2.1（67）。保留 `local.hansearch.mac`。打包腳本不會安裝 App。已透過 Apple Developer 官網取得 Developer ID Application 憑證，核對 G2 憑證鏈、鑰匙圈配對私鑰與簽章時間戳記。發行用的 App 啟用 Hardened Runtime，包含 Apple Events 自動化和行事曆存取權限。

App 及 DMG 均已通過 Apple 公證與 Gatekeeper 驗證。ZIP 內為附有票證的 App。公開安裝檔與校驗碼請見 [GitHub Release](https://github.com/Enoooch0921/Spotlight-Han/releases/tag/v1.2.1)。本機打包產生的 `verification.txt` 及完整校驗表另供維護者核對。早期測試包使用相同版本號，驗證狀態不同。

## 發行前準備

自 1.2.1（67）起，Release 簽章須包含 Apple Events 自動化與行事曆存取（`com.apple.security.personal-information.calendars`）。打包時也會檢查 `NSCalendarsFullAccessUsageDescription`。驗收時請使用尚未決定行事曆權限的測試帳號，在「資料來源」連接行事曆，確認 macOS 顯示完整取用提示，允許後等候狀態變成「已更新」。

1. 已有可用簽章身分時直接沿用。若要建立新身分，由有權限的持有人在 [Apple Developer](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) 上傳發行機產生的 [CSR](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request/)，下載 Developer ID Application 憑證並在同一台 Mac 匯入。請勿把簽章材料加入專案。
2. 在鑰匙圈確認憑證下有私鑰。用 `security find-identity -v -p codesigning` 查看有效身分。若同一團隊有多個相符身分，使用 `HAN_SIGN_SHA1` 指定憑證指紋。
3. 依 [Apple 公證工作流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow/)在自己的終端機互動建立公證設定檔。已有設定檔可直接設定 `HAN_NOTARY_PROFILE`。密碼只在受信任的本機提示中輸入，避免出現在命令參數、聊天、Git 或日誌。

```sh
xcrun notarytool store-credentials Spotlight-Han
export HAN_TEAM_ID='在此填入發行團隊的十碼識別碼'
export HAN_NOTARY_PROFILE='Spotlight-Han'
./script/package_release.sh --preflight
./script/package_release.sh --distribution
```

## 重用已公證的 App

如果已用 Xcode 的 Developer ID 流程上傳 Spotlight Han，請保留原本的 `.xcarchive`。設定發行團隊的 `HAN_TEAM_ID`，然後執行下列指令。腳本只處理包含單筆 Developer ID 提交的 Spotlight Han 封存檔，會核對團隊和憑證，並且不重傳 App。

```sh
./script/finish_xcode_release.sh "/path/to/Spotlight Han.xcarchive"
```

結束碼 75 表示 Apple 還在處理。結束碼 69 表示已經驗證 App 與 ZIP，但 DMG 仍需設定公證身分。完成設定後重跑同一指令即可。若 DMG 已經送出且連線中斷，請先查看這次工作的 `dmg.log` 與提交收據。腳本不會自行重複上傳。

若已在 Xcode 使用 Developer ID 完成公證，將 `HAN_NOTARIZED_APP` 設為匯出後的 App 絕對路徑，再執行 `./script/package_release.sh --distribution`。腳本會核對簽署憑證指紋、團隊、Bundle ID、執行檔、權限、票證與系統評估，沿用已核准的 App，僅提交新 DMG。重新建置或重簽會使原有票證失去對應，請勿以舊 App 路徑發行新版本。進行下一版建置前，先用 `unset HAN_NOTARIZED_APP` 清除該設定。

公證尚在處理時，請保留 Xcode Archive，或保留命令列上傳時產生的 `*-submission.json` 及該次建置目錄。可用 `xcrun notarytool info 提交識別碼 --keychain-profile Spotlight-Han` 查詢該次進度。不要為了查詢而重複送出相同檔案。

## 檢查產物

- `./script/package_release.sh --local` 供開發與 CI 使用。預設以 ad hoc 簽章建置，不會送出公證。正式模式要求 Developer ID Application、正確 Team、時間戳、Hardened Runtime、Apple Events 自動化及行事曆存取權限。任何一關失敗都會停止。
- 明確指定 `--signed-preview` 時只驗證簽章與封裝，不會提交公證。若同時指定已公證的 App，則會驗證其票證，DMG 仍只有簽章。正式模式遇到錯誤會停止，不會降級交付。
- 全新建置的正式模式先提交 App ZIP，取得 Accepted 後在 App 附加並驗證票證，重建交付 ZIP，再簽署、公證及驗證 DMG。保留輸出目錄中的 `verification.txt`。詳見 [Apple 公證與裝訂說明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)。
- 所有打包模式都會掛載 DMG、解壓 ZIP、驗證 App 簽章和時鐘捷徑，並比對主程式。進入腳本最後列出的 `outputs/releases/` 子目錄，執行 `shasum -a 256 -c SHA256SUMS.txt`。正式模式另以 `spctl` 驗證 App 及映像檔，在暫存副本加上隔離屬性並執行 `syspolicy_check distribution`。請保留系統安全防護。成功交付後腳本會清理本次打包暫存的三份 App 及公證上傳用 ZIP，保留提交收據和驗證紀錄。若途中失敗則保留暫存檔以便排查。
- 正式驗收還需要在乾淨的測試帳號透過瀏覽器取得有下載標記的副本。核對校驗值、拖到 Applications、啟動、測試授權後，再以合成資料測試覆蓋更新。確認快捷鍵、登入項目、偏好、資料夾書籤、索引、備忘錄、Mail、聯絡人、行事曆、提醒事項與捷徑。不得以舊版個人資料做實驗。模擬隔離檢查無法取代這一步。
- 發布前先核對最終成品。腳本不會建立 Git 標籤、推送或發布 Release。
