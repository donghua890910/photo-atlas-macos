# 更新记录 / Changelog

## 未发布 / Unreleased

## v0.4.15 · 2026-12-04

### 中文

- 同义词合并后最多保留 10 个不同的画面关键词，并在说明里保留其中具体的物体和场景。OCR 文字仍可搜索。有可用的识别结果会自动排队写回。
- 照片从当前可访问的图库中找不到时，停止反复尝试。恢复访问后可从智能扫描重新排队。iCloud 等暂时取图失败仍会重试。
- 扫描进度或后台状态发生变化时才通知界面，减少等待和暂停时的重复更新。

### 验证与兼容性

- 回归样例的画面关键词从 7 个增至 10 个，补出树、草地和天空。3 张公开实拍样片里，房屋说明补出可见的门，另外两张结果一致。这组样片用来核查细节，整库准确率仍待实测。
- 同一台 Mac 上交替测试两版识别进程，每版 3 张公开照片各测 5 次。每张识别中位耗时均为 0.18 秒，CPU 时间中位数均为 0.17 秒，峰值常驻内存为 78.33 和 78.59 MiB。进程数据包括启动、图片解码和识别。全库扫描、写回吞吐和应用整体资源用量仍待实测。
- 用实际扫描控制器在同一隔离图库中读取 12 次未变化的队列，界面状态通知从 60 次降为 0 次。加入任务后，新版仍会更新待识别数。
- 适用于 Apple 芯片和 macOS 13 或更新版本。安装包使用临时签名，可继续现有队列，macOS 可能要求重新授权照片访问和自动化。GPS 城市和地区仍依据 Photos 本地地址缓存。

### English

- Merge synonyms before selecting up to 10 distinct image keywords. Captions include the specific objects and scenes from that selection. OCR text remains searchable, and usable results are queued for automatic writeback.
- Stop retrying photos missing from the accessible library. Use Smart Scan to queue them again after restoring access. Temporary failures, such as iCloud preview timeouts, still retry.
- Update the scan interface when progress or worker state changes, reducing repeated updates while paused or waiting.

### Validation and compatibility

- A regression case went from 7 to 10 image keywords and recovered tree, grass, and sky. In three public photos, the new cottage caption included its visible door. The other two results matched. Library-wide accuracy remains to be measured.
- On one Mac, alternating builds, each build ran five timed passes on each of three public photos. Median per-photo wall time was 0.18 seconds and median CPU time was 0.17 seconds in both builds. Peak resident memory was 78.33 MiB before and 78.59 MiB after. This covers process launch, image decoding, and recognition. Full-library throughput and overall resource use remain to be measured.
- In the same isolated library and over 12 unchanged reads, scan status notifications fell from 60 to zero. Adding a scan task still updated the pending count.
- The ad hoc signed disk image targets Apple silicon and macOS 13 or later. Existing scan queues carry over. macOS may ask for Photos and Automation permissions again. City and region keywords depend on the local Photos address cache.

## v0.4.14 · 2026-12-02

### 中文

- 扩充 19 个常见物体的中文说明和搜索关键词，包括桌子、窗户、围栏、牛仔裤和常见水果。复用本机 Vision 已给出的标签。
- 为照片写回历史增加索引，缩短大图库中地点待写队列检查和扫描进度查询的耗时。

### 验证与兼容性

- 在 36,000 张合成图库中，有一张排在队尾的照片可补写地点。完整扫描进度查询中位数从 505.0 毫秒降至 41.9 毫秒，首个可写地点查询从 472.0 毫秒降至 23.3 毫秒，两版返回的计数和候选相同。
- 同一合成库各运行一次查询探针，含 1 次预热及 21 次计时查询。进程总 CPU 时间从 11.27 秒降至 1.01 秒，峰值常驻内存为 19.0 和 19.3 MiB。真实图库中应用的 CPU 和内存仍待实测。
- 对照 3 张公开照片，分别补出桌子、围栏与窗户等房屋细节，以及梨和苹果。此次对照验证中文标注覆盖率，整库识别准确率、扫描与写回吞吐仍待实测。
- 安装包适用于 Apple 芯片和 macOS 13 或更新版本。现有队列可以继续使用，照片访问和自动化可能需要重新授权。地点词仍依赖 Photos 本地地址缓存。

### English

- Use existing Vision results to describe and tag more everyday objects in Chinese, including tables, windows, fences, jeans, and common fruit.
- Index photo write history to speed up location queue checks and scan progress queries in large libraries.

### Validation and compatibility

- In a synthetic 36,000-photo library with one eligible photo at the end of the location queue, median scan-progress query time went from 505.0 ms to 41.9 ms. The median time to find the first eligible photo went from 472.0 ms to 23.3 ms. Counts and the selected photo matched.
- In one run per build on that fixture, with one warmup and 21 timed queries, total CPU time for the query probe fell from 11.27 seconds to 1.01 seconds. Peak resident memory was 19.0 and 19.3 MiB, respectively. Live app resource use has yet to be measured.
- Three public photos confirmed additional Chinese labels for a table, cottage features, and apples and pears. Library-wide recognition accuracy and live scan and writeback throughput have yet to be measured.
- The installer targets Apple silicon and macOS 13 or later. Existing queues carry over. macOS may request Photos and Automation permissions again. Place names depend on the local Photos address cache.

## v0.4.13 · 2026-11-28

### 中文

- 暂停后可在智能扫描页批量重试未识别照片。已有空结果的照片用 2048 像素预览重试，恢复出的说明和关键词自动写回。
- 后台恢复时把待核验写入分散到正常写回之间处理。超时的核验继续保留状态，其他照片可以先写回。
- 启动后台时自动复查有 GPS、此前至少 24 小时未查到本地地址的照片。匹配后可补写城市和地区。

### 验证与兼容性

- 模拟队列有一笔新写回、两笔旧核验，其中一笔旧核验超时。修复前两笔旧核验先执行，修复后新照片先完成写回。
- 回归测试验证清晰预览重试、有效结果自动写回、低置信结果留在本地记录，以及城市和地区的本地缓存补查。实际识别恢复率、扫描吞吐和 CPU、内存占用仍待实图库实测。
- 维持 macOS 13 或更新版本，安装包面向 Apple 芯片，可沿用现有队列和数据库。临时签名可能需要重新授权。地点关键词取决于 Photos 本地地址缓存。

### English

- Pause Smart Scan to retry unrecognized photos in bulk. Photos with an empty result use a 2048-pixel preview. Recovered captions and keywords are written back automatically.
- Interleave interrupted-write readbacks with normal writes after a restart. Timed-out readbacks keep their verification status while other photos proceed.
- When the worker starts, retry local place lookups for photos that had GPS coordinates but no cached address at least 24 hours ago. Recovered city and region names can be written back.

### Validation and compatibility

- In a simulated queue with one new write and two interrupted writes, one interrupted write timed out during verification. Before the change both readbacks ran first. After the change the new photo was written and verified first.
- Regression tests cover the sharper preview path, automatic writeback of recovered results, local retention of empty results, and retries of cached GPS lookups. Live recognition recovery, throughput, CPU usage, and memory usage still need measurement.
- Requires macOS 13 or later. The installer targets Apple silicon and supports existing queues and databases. Ad hoc signing may require granting access again. Place keywords depend on addresses cached by Photos.

## v0.4.12 · 2026-11-25

### 中文

- 修复写入前多张照片读取超时可能卡住整条队列的问题。AI 和地点写回会将读取失败的照片移到队尾，后台重启后仍保留排队顺序。

- 取消单张照片识别后的写入确认。有效结果自动排队，启动时补排现有待写结果。
- 处理记录区分待写回、暂无识别结果和写后待核验。可用更清晰的预览重新识别暂无结果的照片。
- 按画面区域汇报人物或猫狗数量。对合适的人物区域补充识别，写出高置信的头盔、外套等细节。

- 优化待写回候选查询和扫描页进度统计。包含 36,000 条写回请求的合成队列中，完整进度查询中位数由 11.3 ms 降至 4.4 ms（有可写回照片的样例）。该结果只反映本机数据库查询。

- 支持繁体中文 OCR。已有结果可使用「重新识别并预览」生成建议，供对比或复制。

- 使用 macOS Vision 在本机识别画面标签和中英文文字。批量扫描与单张识别无需下载模型。
- 识别、GPS 地点查询和写回各自推进。最多同时请求两张预览，iCloud 预览超时后重新排队。
- 使用同一次 Photos 脚本调用执行写前比对、写入和读回。保留原始快照及不确定写入的核验流程。
- 匹配照片当前 GPS 与 Photos 本地缓存，添加城市和地区关键词。历史照片可单独补地点。
- 扫描页分别显示识别、GPS 和写回进度，并列出待核验、待补地点及识别重试。

### 验证与兼容性

- 使用 3 张各超时 25 秒的模拟照片和 1 张可读照片测试。0.4.11 在模拟的 200 秒内一直重试前 3 张，0.4.12 在模拟的 75 秒后处理并核验第 4 张。
- 0.4.11 的单台 Mac 实图库抽样中，60 秒核验写回 46 张。Photo Atlas 前台、后台及其写回脚本的合计 CPU 中位数为单核的 23.6%，内存采样峰值为 193 MiB。该数据不含系统“照片”应用。0.4.12 的实图库吞吐与资源使用尚未测量。
- 公开样例验证双人位置与服饰细节，并验证简体中文、繁体中文和英文 OCR。样例规模不足以估算整库识别准确率。
- 支持 Apple 芯片与 macOS 13 或更新版本，可沿用现有数据库和队列。临时签名的新版本可能要求重新授予照片访问和自动化权限。GPS 关键词取决于“照片”的本地地址缓存。

### English

- Move photos that fail metadata reads to the end of the AI and location writeback queues. The updated order survives a worker restart.

- Automatically queue usable single-photo results and backfill eligible existing results on startup.
- Distinguish pending writeback, unavailable recognition, and write verification in the history. Retry individual photos with a larger preview.
- Describe the positions of multiple subjects and classify suitable person regions for high-confidence clothing and equipment details.

- Use targeted indexes for automatic-write selection and scan progress counts. With 36,000 synthetic write requests and eligible photos, median scan progress queries fell from 11.3 ms to 4.4 ms. This measures local database queries.

- Recognize Traditional Chinese text. Preview a fresh description for a previously indexed photo and copy it for review.

- Use macOS Vision on-device for image labels and Chinese and English text in both batch and single-photo recognition.
- Run recognition, GPS lookup, and writeback independently. Keep at most two previews in flight and retry timed-out iCloud previews.
- Check existing metadata, write changes, and verify the readback in one Photos script call. Keep the original snapshot and recovery for uncertain writes.
- Match current GPS coordinates with cached Photos place names for city and region keywords. Existing results can receive separate location updates.
- Show separate recognition, GPS, and writeback stages with verification, location updates, and recognition retries.

### Validation and compatibility

- With three simulated 25-second metadata read timeouts, 0.4.11 kept retrying those three photos for the 200-second test. 0.4.12 reached and verified a fourth readable photo after 75 simulated seconds.
- A 60-second live-library sample of 0.4.11 completed 46 verified writes. The Photo Atlas processes and writeback scripts used a median of 23.6% of one CPU core and peaked at 193 MiB sampled resident memory, excluding the Photos app. Live throughput and resource use for 0.4.12 have yet to be measured.
- Public samples cover subject positions, clothing details, and Simplified Chinese, Traditional Chinese, and English OCR. The sample set is too small to estimate library-wide accuracy.
- Requires Apple silicon and macOS 13 or later. The existing database and queue carry forward. Updating an ad hoc signed build may require granting Photos and Automation permissions again. Location keywords depend on addresses already cached by Photos.
