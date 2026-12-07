# Skija 0.93.6 for Android · v5（文字渲染崩溃修复）

## 这次修的是什么

v4 已经能正常拿到 GL 上下文（日志里能看到 `GrDirectContext::MakeGL -> 0x...`），
但一画到**文字**就 SIGSEGV：

```
#  SIGSEGV (0xb) at pc=0x0000007ad8ab1dd8
# Problematic frame: v  ~BufferBlob::jni_fast_GetIntField
C  [libskija.so+0x9be1b4]  Java_org_jetbrains_skija_shaper_Shaper__1nShapeBlob+0x74
j  org.jetbrains.skija.shaper.Shaper._nShapeBlob(JLjava/lang/String;JLorg/jetbrains/skija/shaper/ShapingOptions;FFF)J+0
```

### 根因：Java 侧是 0.93.6，native 侧是 0.93.0

jar 里打包的 `skija-shared-0.93.6.jar` 调用的是 **0.93.6 的 JNI 签名**：

| 方法 | 0.93.6（Java 实际调用的） | 0.93.0（我们编译的源码） |
|---|---|---|
| `_nShapeBlob` | `(J, String, J, ShapingOptions, F, F, F)` | `(J, String, J, FontFeature[], boolean, F, F, F)` |
| `_nShapeLine` | `(J, String, J, ShapingOptions)` | `(J, String, J, FontFeature[], boolean)` |
| `_nShape` | `(J, J, Iterator×4, ShapingOptions, F, RunHandler)` | `(J, J, Iterator×4, FontFeature[], F, RunHandler)` |
| `FontMgrRunIterator._nMake` | `(J, J, ShapingOptions)` | `(J, J, J)` |

0.93.0 的 native 把 `ShapingOptions` 对象当成 `jobjectArray` 来用，
`GetObjectArrayElement` 越界返回 NULL，接着 `GetIntField(NULL, ...)` 就崩了。

**0.93.6 的 native 源码官方没有放出来**（JetBrains/skija 的 tag 最高只到 0.93.0，
HumbleUI/skija 从 0.96.0 才有），所以这里用 `javap` 反查 0.93.6 的 JNI 描述符，
在 0.93.0 源码上补了一层 ABI 兼容实现（`-DSKIJA_SHAPER_0936`）：

- 新增 `ShapingOptions` 字段读取：`_fontMgr` / `_features` / `_leftToRight`
- 四个 shaper 相关 native 全部改写成 0.93.6 签名
- 其余 788 个 native 已经逐一比对（`javap` 描述符 ↔ C++ 形参数），无签名冲突

## 安装

把 `LeaderNextGen-android.jar` 丢进 `.minecraft/mods/`，删掉原来的 `LeaderNextGen-0.1.jar`。

第一次进游戏时，日志里应该能看到：

```
[skija-gl-java] bundled libskija.so = 17346528 B, cache = /data/user/0/.../skija_0.93.6-android-v5/libskija.so (absent)
[skija-gl-java] removing obsolete cache dir /data/user/0/.../skija_0.93.6-android-v4
[skija-gl] [gl-first] GL_VERSION = 4.6.0 MobileGL ...
[skija-gl] GrDirectContext::MakeGL -> 0x...
[skija-gl] Shaper._nShapeBlob(6 chars) -> blob 0x...     ← v5 新增
```

如果还是崩，把 `crash reports` 或 FCL 日志发我，重点看：

- 有没有 `[skija-gl] Shaper.` 开头的行
- `Problematic frame` 里的 `libskija.so+0x...` 偏移

## 产物校验

| 文件 | 大小 | sha256 |
|---|---|---|
| `libskija.so` | 17,346,528 | `1ea86f85fea14807d4d5b666a4782ae4b13898ce53c580f0132e611957e6d61c` |
| `skija-android-0.93.6.jar` | 6,761,786 | `e4a1971fe7980f74d4798ce7902acffabdd6944a6b6c86f35a2e07f779be4271` |
| `LeaderNextGen-android.jar` | 60,422,263 | `bde6f82069fe37545824f0a6bcbfb922759d19a190ee615e3912f79d73e42f29` |

## 已知限制

- `ShapingOptions._approximateSpaces` / `_approximatePunctuation` 在 skia m93 里没有对应实现，目前忽略
- 0.93.6 新增的 `org.jetbrains.skija.Pixmap` 一组 native（约 26 个）没有实现，若 mod 用到会报 `UnsatisfiedLinkError`
