---
name: kais-TTS-agent
version: 1.0.0
description: "基于 Qwen3-TTS 1.7B 的拟人化语音生成管线。融合 Orpheus-TTS 情感标签方案 + SSML 韵律控制 + 自然语言指令，通过 Speech-AI-Forge API 驱动高质量语音合成。支持情感标签注入、语速/语调/停顿精细控制、多角色旁白、参考音频风格迁移。触发词：TTS生成, 语音生成, 拟人化语音, 情感TTS, AI配音, kais-tts, TTS agent, 语音合成, express speech, emotional TTS, 旁白生成, 角色配音"
---

# kais-TTS-agent

基于 Qwen3-TTS 1.7B 的拟人化语音生成 Agent。将文本自动转换为带情感、韵律和风格控制的自然语音。

## 架构概览

```
输入文本 → [情感分析] → [标签注入] → [SSML/指令增强] → Speech-AI-Forge API → 音频输出
                ↑              ↑              ↑
          Orpheus 方案    ChatTTS 标记    Qwen3 指令
          情感标签体系    韵律控制       VoiceDesign
```

## 核心能力

### 1. 情感标签系统（Orpheus 方案适配）

在文本中嵌入情感标签，实现句子/段落级别的情感切换。

**情感标签集**：
```
基础情感: (happy) (sad) (angry) (fearful) (surprised) (calm)
扩展情感: (whispering) (shouting) (laughing) (crying) (sarcastic) (playful)
                (excited) (nervous) (serious) (gentle) (confident)
效果标签: (pause) (long_pause) (breath) (sigh) (clear_throat)
强度修饰: (emotion:0.3) ~ (emotion:1.0)
```

**标签堆叠示例**：
```
(calm) 今天天气不错。
(surprised:0.8) 等一下——你刚才说什么？
(laughing)(playful) 开玩笑的啦！
(sad)(whispering) 有些事情，说不出口。
(angry:1.0)(shouting) 我受够了！
```

### 2. 韵律控制（ChatTTS 风格标记）

```
句子级:
  [oral_0~9]    口语化程度 (0=正式, 9=非常口语)
  [laugh_0~2]   笑声概率
  [break_0~7]   停顿时长

词级:
  [uv_break]    短停顿
  [laugh]       插入笑声
  [lbreak]      长停顿
```

### 3. 自然语言指令（Qwen3-TTS 原生）

通过 Speech-AI-Forge 的 instruction 参数传递：

```
"用温柔缓慢的语速朗读，带有淡淡的忧伤"
"以激动的语气，语速稍快，像一个好消息"
"用讲故事的方式，自然随意，带点幽默感"
"严肃正式的播报风格，吐字清晰，语速平稳"
```

## 工作流程

### 步骤 1：文本预处理

<!-- FREEDOM:low -->

1. 接收原始文本
2. 清理 HTML 标签、特殊字符（保留标点）
3. 按句子/段落分段（每段 ≤ 200 字符，避免超出模型上下文）
4. 识别对话 vs 旁白 vs 描述性文本

### 步骤 2：情感与风格分析

<!-- FREEDOM:high -->

分析文本内容，自动决定情感标签和风格：

1. **自动情感标注**（如果用户未手动指定）：
   - 分析句子语义和上下文
   - 选择最合适的情感标签
   - 设定情感强度（0.3-1.0）

2. **风格匹配**：
   - 对话场景 → 口语化 + 自然停顿
   - 旁白/叙述 → 正式 + 稳定语速
   - 情感高潮 → 增强表达 + 适当加速
   - 沉思/内心独白 → 缓慢 + 低音量

3. **角色识别**（多角色文本）：
   - 检测不同说话人
   - 为每个角色分配不同的音色指令

### 步骤 3：标签注入与指令生成

<!-- FREEDOM:low -->

将情感标签转换为 Qwen3-TTS 可理解的格式。**关键适配逻辑**：

#### 方案 A：VoiceDesign 模型 + 自然语言指令（推荐）

Qwen3-TTS 的 VoiceDesign 模型原生支持自然语言指令，最接近拟人化目标。

```python
# 情感标签 → 自然语言指令映射
EMOTION_TO_INSTRUCTION = {
    "happy": "愉快开朗的语气，语速适中偏快",
    "sad": "低沉忧伤的语气，语速缓慢",
    "angry": "愤怒激动的语气，语速快，音量稍大",
    "calm": "平静温和的语气，语速平稳",
    "surprised": "惊讶的语气，语速突然加快",
    "fearful": "紧张害怕的语气，声音微微颤抖",
    "whispering": "轻声细语，非常低的音量",
    "shouting": "大声喊叫，音量最大",
    "laughing": "带着笑意的语气",
    "serious": "严肃正式的语气，吐字清晰",
    "gentle": "温柔亲切的语气，语速缓慢",
    "playful": "调皮活泼的语气",
    "excited": "兴奋激动的语气，语速快",
    "nervous": "紧张不安的语气，略带结巴",
    "confident": "自信有力的语气，吐字清晰",
    "sarcastic": "讽刺调侃的语气",
}

# 强度映射
def get_instruction(emotion, intensity=0.8):
    base = EMOTION_TO_INSTRUCTION.get(emotion, "自然的语气")
    modifiers = []
    if intensity > 0.7:
        modifiers.append("情感表达要强烈明显")
    elif intensity < 0.4:
        modifiers.append("情感表达要含蓄微妙")
    if modifiers:
        return f"{base}，{'，'.join(modifiers)}"
    return base
```

#### 方案 B：Base 模型 + 参考音频（高质量克隆）

```python
# 使用带目标情感的参考音频 + 文本
# 1. 选择匹配目标情感的参考音频片段
# 2. 提供参考音频和对应文本
# 3. 模型会同时克隆音色和情感风格
```

#### 方案 C：混合方案（最佳效果）

1. 用 VoiceDesign 生成带目标情感描述的音色
2. 将该音色传递给 Base 模型做语音克隆
3. Base 模型再通过 instruction 微调情感

### 步骤 4：调用 Speech-AI-Forge API

<!-- FREEDOM:low -->

**API 端点**：`http://<windows-ip>:7870`（Speech-AI-Forge 默认端口）

**核心接口**：

```bash
# 文本转语音（Qwen3-TTS）
curl -X POST "http://<windows-ip>:7870/v1/audio/speech" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "Qwen3-TTS",
    "input": "要合成的文本",
    "voice": "default",
    "instruction": "用温柔缓慢的语速朗读",
    "response_format": "wav",
    "speed": 1.0
  }'
```

**多角色旁白示例**：
```bash
# 角色 A - 旁白
curl -X POST "http://<windows-ip>:7870/v1/audio/speech" \
  -d '{
    "model": "Qwen3-TTS",
    "input": "在一个宁静的小镇上，住着一位老画家。",
    "instruction": "用讲故事的方式，语速缓慢，充满画面感",
    "voice": "narrator"
  }'

# 角色 B - 对话
curl -X POST "http://<windows-ip>:7870/v1/audio/speech" \
  -d '{
    "model": "Qwen3-TTS",
    "input": "你看到那幅画了吗？那是我年轻时的作品。",
    "instruction": "老人回忆往事的语气，带着怀旧和淡淡的忧伤",
    "voice": "old_man"
  }'
```

### 步骤 5：后处理与输出

1. **音频拼接**：多段音频按顺序拼接
2. **音量归一化**：统一响度（可选）
3. **格式转换**：输出 WAV/MP3（默认 WAV）
4. **发送到聊天**：通过 Telegram 发送音频文件

## 使用方式

### 基础用法

```
用户: 帮我用 TTS 朗读这段话：今天阳光明媚，适合出门走走
→ 自动分析情感(calm/happy)，注入标签，调用 API，返回音频
```

### 指定风格

```
用户: 用讲故事的语气朗读这段旁白
用户: 用新闻播报的风格
用户: 模仿老人说话的语气
→ 映射为自然语言指令，传递给 VoiceDesign
```

### 手动情感标签

```
用户: 朗读这段：(calm)森林很安静。(surprised)突然一声巨响！(fearful)我的心跳加速了
→ 解析标签，分段调用，每段使用不同指令
```

### 多角色配音

```
用户: 给这段对话配音，旁白用沉稳男声，小女孩用活泼语气
→ 识别角色，分配音色和情感，分段生成
```

## Windows 端部署参考

### Speech-AI-Forge 配置

- **地址**: 192.168.71.38（Windows 端）
- **端口**: 7870（默认）
- **GPU**: RTX 3060 Ti 8GB
- **模型**: Qwen3-TTS-12Hz-1.7B-Base + Qwen3-TTS-12Hz-1.7B-VoiceDesign
- **Tokenizer**: Qwen3-TTS-Tokenizer-12Hz

### 参考音频库

在 Speech-AI-Forge 中准备多种情感风格的参考音频（5-15秒）：
- 平静叙述、激动兴奋、悲伤低沉、愤怒咆哮、温柔亲切、紧张恐惧
- 每种情感准备 2-3 个样本，覆盖不同音色

### 启动命令

```powershell
# Windows 端
cd Speech-AI-Forge
python launch.py
# 或指定模型
python launch.py --model Qwen3-TTS
```

## 情感标签 → 指令映射表

详见 `references/emotion-mapping.md`

## API 参数速查

详见 `references/api-params.md`

## 注意事项

1. **分段长度**：每段 ≤ 200 字符，超长文本自动分段
2. **标签格式**：使用 `()` 包裹（区别于 ChatTTS 的 `[]`）
3. **向后兼容**：无标签时使用默认自然语气
4. **参考音频质量**：5-15 秒、无噪音、清晰发音
5. **显存管理**：RTX 3060 Ti 8GB，避免并行请求，逐段生成
6. **中英文混合**：Qwen3-TTS 原生支持中英文，无需特殊处理

## 限制与已知问题

1. Qwen3-TTS Base 模型的 instruction 参数效果不如 VoiceDesign 模型
2. 内联情感标签（Orpheus 方案）需要预处理转换为自然语言指令，Qwen3-TTS 不原生解析标签
3. 多角色切换时，每段需单独 API 调用，拼接处可能有韵律断裂
4. 社区正在讨论 Qwen3-TTS 原生支持内联标签（[#238](https://github.com/QwenLM/Qwen3-TTS/discussions/238)），未来可能原生支持
