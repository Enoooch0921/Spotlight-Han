# Spotlight Han

[繁體中文](README.md) · English

**Find the Mac app or file you remember, even when its Chinese script is different.**

An open-source macOS Spotlight alternative with Traditional/Simplified Chinese matching and an independent local filename index.

**[Download v1.2.1 for Apple Silicon (DMG)](https://github.com/Enoooch0921/Spotlight-Han/releases/download/v1.2.1/Spotlight-Han-1.2.1-macOS-arm64.dmg)** · [ZIP](https://github.com/Enoooch0921/Spotlight-Han/releases/download/v1.2.1/Spotlight-Han-1.2.1-macOS-arm64.zip) · [SHA-256](https://github.com/Enoooch0921/Spotlight-Han/releases/download/v1.2.1/SHA256SUMS.txt) · [Release notes](https://github.com/Enoooch0921/Spotlight-Han/releases/tag/v1.2.1) · [Report an issue](https://github.com/Enoooch0921/Spotlight-Han/issues)

macOS 14 or later · Signed with Developer ID · Notarized by Apple

## What's new in v1.2.1

- Fixed Calendar authorization. If permission stayed pending, reconnect Calendar under Settings → Data Sources and allow full access in the macOS prompt.
- The search panel and menu bar stay responsive while a slow app opens.
- Redesigned setup and settings. Skip folders and data sources during setup and add them later from the sidebar.

## Search features in v1.2

- Type `上個月修改的 Word 文件` to find Word documents modified last month. Click a filter to change the date or file type.
- Preview PDF matches, speaker notes and subtitle timestamps beside your results. Jump to a matching line in a paired video.
- Press **⌘K** to copy a path, save a favorite or assign a search alias.

## The problem

A file is named `会议记录.docx`, but you type `會議記錄`. A Word document mentions `台北出差`, and you want to find the matching passage. Or you need a video urgently and want to search the folders you actually use.

Han matches both Chinese scripts while keeping original filenames and text. Filename and video search uses its own index of folders you select. Document text is indexed locally in selected folders and persisted across launches. Spotlight is an optional supplement, disabled by default.

In v1.2, Han recognizes regional vocabulary such as 影片/視頻 and 隨身碟/U盤. Add your own word pairs in Search Settings. Secondary matches explain which alternative, homophone or spelling matched.

New users get an optional in-app guide. The guide has six steps with separate Pinyin and Zhuyin app examples, covering search examples, shortcuts and resume behavior, file scopes, personal sources, everyday tools and a real setup summary. Replay it from the menu or Updates & About.

## What it does

- Launch apps and search filenames, videos, Word/PDF/PowerPoint/Excel/text content, with visible cross-script keyword highlights and hit-centred excerpts.
- Index images and scanned PDF pages locally with Apple Vision, retaining cross-script excerpts and PDF page numbers. OCR defaults to external power, slows during use and pauses for low power, elevated temperature, running Logic Pro/Final Cut Pro or detected audio activity. This is conservative scheduling; editing/recording workload energy comparisons are not yet available.
- Select a file and press Space to preview it. PDFs jump to indexed hit pages and highlight text. Short text files and subtitles scroll to the first highlighted match. Other supported formats open in Quick Look. Normal typing spaces remain available.
- Recover standard Zhuyin keyboard app queries such as `rnr` for 計算機 when you forgot to switch input methods; exact query matches stay ahead.
- Convert Taiwan units (`20坪換平方公尺`, `3台斤換公斤`), ROC years (`115年` → 2026) and natural temperature queries. Bare degrees follow the system temperature preference unless overridden in Han.
- Search authorised Notes, Contacts, Calendar, Reminders and a limited Mail scope. Source status distinguishes fresh data, stale/partial copies and failed reads, with timestamps.
- Refresh already-authorised sources in the background without requesting new permissions. Calendar and Reminders refresh every 5 minutes and after change notifications; other connected sources and document indexes every 15 minutes. Refresh can be disabled.
- Create an event with `cal` + Tab, then `tomorrow at 3pm meeting for 30 minutes`. Use `rem` + Tab for a reminder. Chinese works too: `明天下午三點到四點開會`, `30分鐘後喝水`.
- Return opens an editable review. Only **Confirm creation** or ⌘Return writes the item. Choose a saved default calendar or change the calendar for one event.
- Sort event search results by upcoming first, newest date first or oldest date first.
- Calculate expressions, convert units/currencies, open system settings panes and optionally translate queries with Apple's local Translation framework.

Date parsing uses a bundled, pinned [Chrono](https://github.com/wanasit/chrono) parser plus Han-specific Chinese rules in JavaScriptCore. No API key, Node.js runtime or model download is needed for event parsing. One-time items and daily, weekly or monthly recurrence are supported, with review before creation. Unsupported or ambiguous clauses require editing. See [third-party notices](THIRD_PARTY_NOTICES.md).

## Install and try

Open the DMG and drag Spotlight Han to Applications. If you are upgrading, quit Han from the menu bar first. macOS may request permissions again when you switch from an older signing identity. Press **Control + Option + Space** to search.

- On first open, the Apps panel expands before the grid and sidebar finish loading. You can keep typing or switch categories while it loads.
- Press ↓ in Apps to enter the grid. Hold an arrow key to move through it. Use the Grid and List buttons at the top right to change the layout without losing the selected app.
- Click Apps or File Names again to collapse the panel. Click outside to dismiss it. The launcher opens on the display under the pointer. With an empty query, switching to File Names and back keeps the selected app and scroll position. If you collapse the grid and dismiss the launcher, reopening within three seconds reuses the grid.
- Typing or deleting cancels the previous search. File sorting and preview controls briefly stay in place while results refresh. You can no longer open or drag a stale result. You can clear the query and switch to Apps or File Names while results are still expanding. The panel keeps the new size and the search field stays focused.
- Try 今年三月的教會簡報 (church presentations from March) or 超過 1GB 的影片 (videos over 1 GB). Edit a filter by clicking its label or remove it with ×.
- Press **⌘K** or right-click to copy a match, save a favorite, inspect indexing, set an alias or move a regular file on the same volume. Use the sidebar button for a split preview.
- Selected full-text folders support Word paragraphs, PDF hits, slide notes, spreadsheet cells and SRT/VTT timecodes. Use Play to start a compatible video with the same base name in the same folder.
- Adding common folders preserves your separate Spotlight setting. Favorites store file paths locally and only influence existing results.

[Release notes](docs/releases/v1.2.1.md) · [Validation and limits](docs/validation/README.md) · [Preparing a signed build](docs/distribution.md)

## Build from source

With an SDK for macOS 26 and Swift 5.9 or later:

```sh
git clone https://github.com/Enoooch0921/Spotlight-Han.git
cd Spotlight-Han
./script/build_and_run.sh
```

The app targets macOS 14+, but macOS 14/15 and Intel hardware still need real-device validation. Press Control + Option + Space to toggle the launcher, then select the folders to index. You can customise the shortcut or use ⌘Space after turning off the original Spotlight binding. Dismissing with the same shortcut or Escape returns focus to the originating app. Interface languages: system, Traditional Chinese, Simplified Chinese and English.

Private sources require macOS permissions. Valid grants are reused; revoked access pauses background refresh and shows a reconnect state. Local development signing changes can require reauthorisation.

## Privacy and current limits

Search data stays on the Mac. Personal-source copies stay in memory; selected document text is persisted in the local Han index. Filename metadata is cached locally. There is no analytics service or automatic query upload. Currency conversion downloads a public daily USD rate table; amounts and query text are not sent. Optional web search only runs when selected. Apple translation requires its language resources and macOS 15+.

Han is an early independent launcher and does not yet match all Spotlight features. There is no unrestricted fuzzy synonym search, realtime exchange-rate feed or Siri/Apple Intelligence integration. OCR only covers accessible, locally downloaded files in selected folders; recognition can be imperfect. Calendar/Reminders confirmation and EventKit object mapping are tested with a fake writer; real-account writes are not performed by automated tests.

[Full guide (Traditional Chinese)](docs/guide.zh-Hant.md) · [Install details](docs/install.zh-Hant.md) · [MIT License](LICENSE)

If Chinese script differences have made a file hard to find, please share a reproducible example using test data. A report with the macOS/Han version, query and expected result is more useful than a broad feature request.

Spotlight Han is an independent project and is not affiliated with Apple.

### Browse apps without typing

Press **⌘1** for a grid or list of local apps. All Apps uses a stable name order; fixed purpose categories, pinning and manual category overrides keep navigation predictable. Recents include only successful launches through Han.

Create your own sidebar categories and drag app icons or list rows into them. Drag any category to reorder. Custom categories offer 22 system icons and can be renamed or deleted. Local suggestions cover Waves, iZotope, audio/video production, Office and common workflows, while preserving manual assignments. Organization stays on this Mac and never moves or deletes installed apps.

Han checks public GitHub releases at most once daily and offers a DMG download when a compatible newer version is available. Manual checks, preview-release preferences and an auto-check switch are included. Installation remains under your control.

App searches such as `logicpro` now match **Logic Pro**; `fcp` / `fcpx` match **Final Cut Pro**. Curated aliases also include `ps`, `ai`, `ae`, `pr`, `vscode` and `ppt`. Local learning prioritizes repeated choices for the same query and gently adapts to preferred result types across apps, Notes and files. Raw queries and contents are not saved or uploaded; learning can be disabled or cleared.

Chinese names support full Pinyin and Zhuyin; only apps automatically match initials (`jsj` / `ㄐㄙㄐ` for Calculator). Search `zdj` for Terminal even with English system app names. Right-click a result to set local custom aliases. Initials are App-only; filenames and personal titles require full phonetic input or an explicit custom alias. Model queries such as dl32 keep their digits.

All searches Han's independent persistent full-text index for selected Word, PDF, PowerPoint, Excel and text files. Background reconciliation reuses unchanged content and removes deleted entries after complete scans. Storage controls, scope removal and per-file failures are visible. Spotlight supplementation is optional and disabled by default.

File results show filesystem creation dates and times, read in the background. Choose relevance, newest first or oldest first; the preference is remembered. Unavailable dates are labelled explicitly and sorted last.
