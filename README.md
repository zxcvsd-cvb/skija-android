# skija-android

给 Fabric mod **LeaderNextGen** 补上 Android 原生 Skija 库。

只保留 Android 侧源码：`android/` 目录 + 本说明。原来那套 GitHub Actions
从零构建 Skia 的流程（`00_check_env.sh` ~ `09_fetch_artifact.sh`、
`CMakeLists.txt`、`.github/workflows/`）已经删掉，历史提交里还能翻到。

## 成品

**[Release v0.93.6-android-v3](https://github.com/zxcvsd-cvb/skija-android/releases/tag/v0.93.6-android-v3)**

| 文件 | 大小 | 说明 |
|---|---|---|
| [`LeaderNextGen-android.jar`](https://github.com/zxcvsd-cvb/skija-android/releases/download/v0.93.6-android-v3/LeaderNextGen-android.jar) | 60.4 MB | **打好补丁的完整 mod**，直接替换原 mod 装进启动器 |
| [`libskija.so`](https://github.com/zxcvsd-cvb/skija-android/releases/download/v0.93.6-android-v3/libskija.so) | 17.3 MB | 裸原生库，arm64-v8a / Android 21+ |
| [`skija-android-0.93.6.jar`](https://github.com/zxcvsd-cvb/skija-android/releases/download/v0.93.6-android-v3/skija-android-0.93.6.jar) | 6.8 MB | 运行时 jar，内含 `LibraryFinder` + `libskija.so` + `skija.version` |

## 为什么需要它

`LeaderNextGen` 用 Skija 做界面。Skija 通过 `org.jetbrains.skija.impl.Library`
按平台加载原生库，而 `Platform.CURRENT` 的判定是「`os.name` 不含 mac / darwin /
windows 即为 LINUX」—— Android 的 `os.name` 就是 `Linux`，所以它走 Linux 分支，
去找：

```
/org/jetbrains/skija/linux/LibraryFinder.class
/org/jetbrains/skija/linux/skija.version
/org/jetbrains/skija/linux/libskija.so
```

官方只发了 windows / macos 的原生库，Android 这三个东西不存在，于是

```
ClassNotFoundException: org.jetbrains.skija.linux.LibraryFinder
```

**Java 代码一行不用改**，把这套补齐就行。

## 目录

```
android/patch_mod.sh                           把 skija-linux 塞进 mod 并改写 fabric.mod.json
android/LibraryFinder.java                     java.io.tmpdir 不可写时的兜底逻辑
android/java_src/org/jetbrains/skija/linux/    同一份 LibraryFinder，按类路径摆好
android/extra/Resources.cc                     补齐 0.93.6 新增的 4 个 JNI 符号
android/extra/DirectContext_android.cc         Android 上接管 makeGL 的 GL bridge（v3）
android/0001-android-jni-version.patch         JNI_OnLoad 在 Android 上返回 1.6
android/build/build_android.sh                 并行编译全部 platform/cc
android/build/cc_one.sh                        单文件编译
android/build/link_android.sh                  链接成 libskija.so
android/build/chunkdl.sh                       分块断点续传下载 NDK
android/tests/LoadTest.java                    验证加载链路
android/RELEASE_NOTES-v3.md                    v3 说明
android/RELEASE_NOTES.md                       最早那版说明（存档）
```

## v3 修了什么

旧的 `v0.93.6-android` 在手机上会崩：

```
java.lang.RuntimeException: Can't wrap nullptr
  at org.jetbrains.skija.impl.Native.<init>
  at org.jetbrains.skija.DirectContext.<init>
  at org.jetbrains.skija.DirectContext.makeGL(DirectContext.java:13)
```

原生库其实**加载成功了**，死在 `DirectContext.makeGL()`。预编译的 `libskia.a`
走 EGL，`GrGLMakeNativeInterface()` 静态依赖**系统** `libEGL.so` /
`libGLESv2.so` 的 `eglGetCurrentDisplay` / `eglGetProcAddress`；而 FCL 的上下文在
它自己的 `libMobileGL.so`（EGL）和 `libSimpleFPEWrapper.so`（GL 入口）里：

```
SFPEW_EGL=/data/app/.../libMobileGL.so
SDL_OPENGL_LIBRARY=.../libSimpleFPEWrapper.so
MOBILEGL_BACKEND_TYPE=DirectVulkan
```

系统 libEGL 在渲染线程上没有当前上下文 → 拿到的函数指针全是空 →
`MakeGL()` 返回 nullptr。

v3 用 `android/extra/DirectContext_android.cc` 接管 `DirectContext._nMakeGL`：
按环境变量找到 launcher 实际在用的库，用 `GrGLMakeAssembledInterface` 重建
`GrGLInterface`，再 `GrDirectContext::MakeGL(iface)`。日志打到 tag `skija-gl`
和 stderr，出问题能看出卡在哪一步：

```
[skija-gl] egl=0x… gl=0x… eglGetProcAddress=0x… extras=5
[skija-gl] [gl-first] GL_VERSION = 4.6.0 MobileGL …
[skija-gl] [gl-first] assembled interface ok (auto)
[skija-gl] GrDirectContext::MakeGL -> 0x…
```

## 用法

最省事：把 `LeaderNextGen-android.jar` 丢进 mods 目录，删掉原来的
`LeaderNextGen-0.1 (2).jar`。

v3 的 jar **只带 Android 原生库**：原来那个 8.7 MB 的 `skija-windows-0.93.6.jar`
（里面是 `skija.dll`）已经删掉了，所以这份 jar 在桌面上跑不起来。要一份桌面/安卓
通吃的，用 `bash android/patch_mod.sh 原mod.jar 输出.jar`（不加 `--strip-windows`）
自己打。

## 关键坑：JNI_OnLoad 版本号

`platform/cc/impl/Library.cc` 原本返回 `JNI_VERSION_1_8`。
**Android 的 ART 只认 1.2 / 1.4 / 1.6**，返回 1.8 会直接
`UnsatisfiedLinkError: JNI_OnLoad returned bad version`，`.so` 根本加载不上。
已改成按平台取值，反汇编确认现在返回 `0x00010006`。
补丁见 [`android/0001-android-jni-version.patch`](android/0001-android-jni-version.patch)。

## 构建方法

本机是 aarch64 Debian，NDK 自带的 clang 是 x86_64 的，跑不起来，所以用系统
`clang++-19` 直接交叉编译，NDK 只当 sysroot / libc++ 来源：

```bash
clang++-19 --target=aarch64-linux-android21 \
  --sysroot=$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot ...
```

- Skia 用预编译 `skia-android-arm64.zip`（m93）
- skija 用 0.93.0 源码的 `platform/cc`（71 个 .cc 全部编译通过）
- 必须 `-nostdlib++`（否则拖进 `libc++_shared.so`）、`-Wl,--start-group` 包静态库、
  显式链 `libunwind.a` 和 `libclang_rt.builtins-aarch64-android.a`，
  再用空 `libgcc.a` 骗过驱动默认的 `-lgcc`
- 补 `-Wl,-z,max-page-size=16384` 满足 Android 15+

## 已知限制

- **只出 arm64-v8a**。armeabi-v7a / x86_64 得换预编译 Skia 重来。
- **没有 Vulkan/Graphite**，走 GL 路径（mod 用的就是 `DirectContext.makeGL()`）。
- mod 本身能不能在 Android 上跑，还取决于启动器的 LWJGL/GL 转译。
