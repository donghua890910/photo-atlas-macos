# 更新记录 / Changelog

## 未发布 / Unreleased

### 中文

- 修复写入前多张照片读取超时可能卡住整条队列的问题。AI 和地点写回会将读取失败的照片移到队尾，后台重启后仍保留排队顺序。

- 取消单张照片识别后的写入确认。有效结果自动排队，启动时补排现有待写结果。
- 处理记录区分待写回、暂无识别结果和写后待核验。可用更清晰的预览重新识别暂无结果的照片。
- 按画面区域汇报人物或猫狗数量。对合适的人物区域补充识别，写出高置信的头盔、外套等细节。

- 优化待写回候选查询和扫描页进度统计。包含 36,000 条写回请求的合成队列中，完整进度查询中位数由 11.3 ms 降至 4.4 ms（有可写回照片的样例）。该结果只反映本机数据库查询。

- 按需检测人物和猫狗，在说明中加入有依据的主体数量和位置，优先写出可辨认的画面细节。
- 支持繁体中文 OCR。已有结果可使用「重新识别并预览」生成建议，供对比或复制。

- 使用 macOS Vision 在本机识别画面标签和中英文文字。批量扫描与单张识别无需下载模型。
- 识别、GPS 地点查询和写回各自推进。最多同时请求两张预览，iCloud 预览超时后重新排队。
- 使用同一次 Photos 脚本调用执行写前比对、写入和读回。保留原始快照及不确定写入的核验流程。
- 匹配照片当前 GPS 与 Photos 本地缓存，添加城市和地区关键词。历史照片可单独补地点。
- 扫描页分别显示识别、GPS 和写回进度，并列出待核验、待补地点及识别重试。

### English

- Move photos that fail metadata reads to the end of the AI and location writeback queues. The updated order survives a worker restart.

- Automatically queue usable single-photo results and backfill eligible existing results on startup.
- Distinguish pending writeback, unavailable recognition, and write verification in the history. Retry individual photos with a larger preview.
- Describe the positions of multiple subjects and classify suitable person regions for high-confidence clothing and equipment details.

- Use targeted indexes for automatic-write selection and scan progress counts. With 36,000 synthetic write requests and eligible photos, median scan progress queries fell from 11.3 ms to 4.4 ms. This measures local database queries.

- Detect people, cats, and dogs when relevant, and describe observed subject counts, positions, and specific visual details.
- Recognize Traditional Chinese text. Preview a fresh description for a previously indexed photo and copy it for review.

- Use macOS Vision on-device for image labels and Chinese and English text in both batch and single-photo recognition.
- Run recognition, GPS lookup, and writeback independently. Keep at most two previews in flight and retry timed-out iCloud previews.
- Check existing metadata, write changes, and verify the readback in one Photos script call. Keep the original snapshot and recovery for uncertain writes.
- Match current GPS coordinates with cached Photos place names for city and region keywords. Existing results can receive separate location updates.
- Show separate recognition, GPS, and writeback stages with verification, location updates, and recognition retries.

The existing database and queue can carry forward. Location results depend on Photos’ local address cache. Full-library throughput still depends on preview availability and Photos writeback.
