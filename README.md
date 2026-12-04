# Photo Atlas

**面向 Apple Photos 的 macOS 本地 AI 照片管理应用**  
**A native macOS app for organizing Apple Photos with local AI**

Photo Atlas 使用 macOS 内置 Vision 在本机识别画面标签和中英文文字，为照片生成说明和关键词。应用可以把结果写入 Apple Photos，提供可暂停的后台队列、处理记录和写入核验。

Photo Atlas uses macOS Vision to recognize image labels and Chinese and English text on-device. It generates captions and keywords, with a resumable background queue, processing history, and verified writes to Apple Photos.

[中文说明](#中文说明) · [English](#english)

![Photo Atlas 智能扫描界面，使用模拟队列 / Smart Scan with a simulated queue](docs/screenshots/smart-scan.png)

[处理记录截图 / Processing history screenshot](docs/screenshots/records.png)

截图展示早期界面，使用模拟数据。 · Screenshots show an earlier interface with synthetic data.

## 中文说明

### 功能

- 在本机生成中文照片说明和关键词，按需检测主体的数量和位置，识别简体中文、繁体中文和英文可见文字。已保存结果可重新识别并预览。
- 自动扫描并写入 Apple Photos，支持暂停、继续以及写入后的回读核验。
- 保存原始元数据快照，支持对具有回执的写入撤销新增关键词。
- 匹配照片当前 GPS 与 Photos 本地地址缓存，追加城市和地区关键词。已写回的照片可补地点。照片浏览支持查看地点和可选的人物候选。
- 按需获取 iCloud 照片预览，在处理记录中搜索和筛选。

### 系统与依赖

- macOS 13 或更新版本，Apple Silicon 推荐。
- Xcode Command Line Tools 和 Swift 6。
- macOS 内置 Vision 提供识别，安装后即可使用。
- 可选的人物候选使用 `~/AI-Photo-Manager/.venv/bin/python` 和 `osxphotos==0.78.0`。地点优先使用默认 Photos 图库已有的本地地址缓存。

```bash
xcode-select --install
Scripts/build-app.sh
```

构建完成后打开 `build/Photo Atlas 0.4.15.app`，按系统提示授权照片访问与照片自动化。在「智能扫描」选择范围后启动，已有队列可点击「继续已有队列」。也可运行 `Scripts/package-dmg.sh` 制作安装镜像。

### 0.4.15 扫描与写回

- 同义词合并后保留更多不同的画面关键词，具体标签也会写进说明。扫描页仅在进度或状态变化时更新。
- 当前图库范围内找不到的照片会停止自动重试，恢复访问后可手动重新排队。
- 新增桌子、窗户、围栏等具体物体的中文说明与关键词。地点待写队列的查询使用照片历史索引。
- 暂停后可批量重试未识别照片。已有空结果会用清晰预览重新识别，有效结果自动写回。
- 后台恢复时交替处理待核验和正常写回；此前未匹配地址的 GPS 照片可补查本地缓存。
- 读取 Photos 元数据超时的照片会移到队尾并延迟重试，让其余可读照片继续写回。
- 单张识别与批量扫描的有效结果均自动排队写回。此版本启动时会补排未入队的现有有效结果。
- 新说明可按画面区域描述人物数量，并在有足够证据时单列服饰和装备。
- 照片识别最多同时处理两张，地点查询和写回可以独立推进。写回保留原始快照和写后核验。
- 扫描页分别显示识别、GPS 地点和写回进度，待核验及待补地点均有独立统计。
- 整库耗时受 iCloud 预览下载、Photos 写回及实际运行时长影响。可用地点取决于当前 GPS 是否能匹配本地地址缓存。

### 后台运行与当前限制

扫描和监护进程声明为用户启动的系统活动，并在扫描时防止系统空闲睡眠。监护进程会重启长时间无响应的处理进程；识别和索引任务会重试，不确定的写入会在正常写回之间逐项核验。重启电脑后，需要打开应用恢复之前的队列。识别、地点查询和写回各自推进。照片预览超时后会重新排队，同优先级下尚未尝试的照片优先。监护超时按包含系统睡眠的单调时钟计算，Mac 恢复运行后可检查是否已超时。长时间关屏运行仍需进一步验证。

### 数据与使用

AI 结果和照片原始元数据快照存放在当前用户的 `~/Library/Application Support/Photo Atlas` 中。应用可以将识别出的文字及敏感内容写入照片关键词。人物与地点索引依赖照片图库的内部结构，系统更新可能影响兼容性。应用使用本地临时签名，macOS 更新权限或更换构建后可能再次请求授权。此版本仍处于开发阶段，建议先用少量照片验证处理效果。

## English

### Features

- Generate Chinese captions and keywords on-device. Detect subject counts and positions when relevant, read Simplified Chinese, Traditional Chinese, and English text, and preview a fresh description for an indexed photo.
- Scan and write to Apple Photos automatically, pause and resume the queue, and verify writes by reading metadata back.
- Keep original metadata snapshots and undo added keywords when a write receipt is available.
- Match the photo’s current GPS coordinates to cached Photos place names and add city and region keywords, including to previously written photos. View location and optional person suggestions in the photo browser.
- Fetch iCloud photo previews as needed and search or filter processing records.

### Requirements and setup

- macOS 13 or later, with Apple Silicon recommended.
- Xcode Command Line Tools and Swift 6.
- Image recognition is built into macOS Vision.
- Optional person suggestions use `~/AI-Photo-Manager/.venv/bin/python` with `osxphotos==0.78.0`. Location lookup uses addresses cached in the default Photos library.

```bash
xcode-select --install
Scripts/build-app.sh
```

Open `build/Photo Atlas 0.4.15.app` and grant Photos and automation access when prompted. Choose a scan scope in the scan view, or resume an existing queue. Run `Scripts/package-dmg.sh` to create a disk image.

### Scanning and writeback in 0.4.15

- Merge synonyms to keep more distinct image keywords and use specific labels in captions. The scan view updates when progress or status changes.
- Photos missing from the accessible library stop retrying. Queue them again after restoring access.
- Add Chinese descriptions and keywords for individual objects, including tables, windows, and fences. A photo history index speeds up location queue checks.
- Pause to retry unrecognized photos in bulk. Photos with an empty result use a sharper preview. Usable results are written back automatically.
- The worker interleaves outstanding readbacks with normal writes after a restart and revisits older GPS photos without cached addresses.
- Photos metadata read timeouts move those photos to the back of the queue and delay their retry while readable photos proceed.
- Single-photo and batch recognition automatically queue usable results. On startup, this version queues existing eligible results that were never queued.
- Captions can describe where subjects are in the frame and list clothing and equipment detected near people.
- Recognition processes up to two photos at once. Location lookup and writeback progress independently. Writes keep the original snapshot and verify the result.
- Smart Scan shows separate stages for recognition, GPS location, and writeback, including outstanding verification and location updates.
- Full-library throughput depends on iCloud preview downloads and Photos writeback. Place names depend on the current GPS coordinates matching an address cached by Photos.

### Background operation and current limits

The scan and supervisor processes declare a user-initiated activity and prevent idle system sleep while scanning. The supervisor restarts an unresponsive worker; it retries interrupted recognition and indexing tasks and checks uncertain writes one at a time between normal writes. After a computer restart, open the app to resume the queue. Recognition, location lookup, and writeback advance independently. Preview timeouts are retried, and untried photos take precedence at the same priority. The watchdog uses a monotonic clock that includes system sleep, so it can check for a stale worker when the Mac is running again. Extended operation with the display off still requires further validation.

### Data and usage

AI results and original metadata snapshots are stored in the current user's `~/Library/Application Support/Photo Atlas` directory. The app can write recognized text and sensitive content into photo keywords. Person and location indexing relies on internal Photos library structures and can be affected by system updates. Builds use ad hoc signing, so macOS may request permissions again after an update. This project is under development. Try a small selection of photos first.

## Tests / 测试

```bash
swift test
python3 -m unittest discover -s Tests
```
