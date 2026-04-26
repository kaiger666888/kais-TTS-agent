# Speech-AI-Forge API 参数速查

## 服务信息

- **地址**: `http://192.168.71.38:7870`
- **API 文档**: `http://192.168.71.38:7870/docs`
- **健康检查**: `GET /health`

## 核心接口

### POST /v1/audio/speech

**OpenAI 兼容的 TTS 接口**

```json
{
  "model": "Qwen3-TTS",
  "input": "要合成的文本",
  "voice": "default",
  "instruction": "用温柔缓慢的语速朗读",
  "response_format": "wav",
  "speed": 1.0,
  "reference_audio": null,
  "reference_text": null
}
```

### 参数说明

| 参数 | 类型 | 必填 | 说明 |
|------|------|------|------|
| `model` | string | 是 | 模型名：`Qwen3-TTS` |
| `input` | string | 是 | 待合成文本（≤200字符/段） |
| `voice` | string | 否 | 音色名或预设 |
| `instruction` | string | 否 | 自然语言风格指令（VoiceDesign 模型效果最佳） |
| `response_format` | string | 否 | 输出格式：`wav`/`mp3`（默认 wav） |
| `speed` | float | 否 | 语速倍率：0.5-2.0（默认 1.0） |
| `reference_audio` | file | 否 | 参考音频文件（声音克隆用） |
| `reference_text` | string | 否 | 参考音频对应的文本 |

### Qwen3-TTS 模型变体

| 模型 | 用途 | 特点 |
|------|------|------|
| `Qwen3-TTS-12Hz-1.7B-Base` | 基础合成 | 声音克隆，instruction 效果有限 |
| `Qwen3-TTS-12Hz-1.7B-CustomVoice` | 自定义音色 | 预设音色，支持 instruction |
| `Qwen3-TTS-12Hz-1.7B-VoiceDesign` | 声音设计 | 自然语言描述创建音色，instruction 效果最好 |
| `Qwen3-TTS-12Hz-0.6B-Base` | 轻量基础 | 速度更快，质量略低 |

### 指令参数（instruction）最佳实践

**有效的指令示例**：
```
✅ "用温柔缓慢的语速朗读"
✅ "以激动的语气，语速稍快"
✅ "像老人讲故事一样，语速缓慢"
✅ "严肃的新闻播报风格"
✅ "轻声耳语，非常低的音量"
```

**无效/效果差的指令**：
```
❌ "happy" （太短，缺少上下文）
❌ "fast" （太模糊）
❌ "用悲伤的语气但是也要开心" （矛盾指令）
```

### 参考音频要求

- **时长**: 5-15 秒
- **质量**: 无背景噪音，清晰发音
- **格式**: WAV 16kHz/24kHz 单声道
- **建议**: 每种目标情感准备独立参考音频

## 批量生成

长文本需要分段调用：

```bash
# 分段调用示例
TEXT="第一段文本..."
curl -s -X POST "http://192.168.71.38:7870/v1/audio/speech" \
  -H "Content-Type: application/json" \
  -d "{\"model\":\"Qwen3-TTS\",\"input\":\"$TEXT\",\"instruction\":\"平静叙述\"}" \
  -o segment_1.wav

TEXT="第二段文本..."
curl -s -X POST "http://192.168.71.38:7870/v1/audio/speech" \
  -H "Content-Type: application/json" \
  -d "{\"model\":\"Qwen3-TTS\",\"input\":\"$TEXT\",\"instruction\":\"激动语气\"}" \
  -o segment_2.wav

# 拼接音频
ffmpeg -i "concat:segment_1.wav|segment_2.wav" -acodec pcm_s16le output.wav
```

## 错误处理

| HTTP 状态码 | 含义 | 处理方式 |
|-------------|------|----------|
| 200 | 成功 | 返回音频二进制 |
| 400 | 参数错误 | 检查 input 长度和格式 |
| 500 | 模型推理失败 | 检查 GPU 显存，重试 |
| 503 | 服务不可用 | 等待后重试 |

## 与 OpenClaw tts tool 的关系

OpenClaw 内置的 `tts` tool 使用云端 TTS（如 ElevenLabs）。kais-TTS-agent 使用本地 Speech-AI-Forge，适用于：
- 需要精细情感控制
- 需要中文高质量合成
- 需要声音克隆
- 需要离线/本地部署
