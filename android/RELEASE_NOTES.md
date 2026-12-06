## Skija for Android (arm64-v8a) — 0.93.6

给 Fabric mod **LeaderNextGen** 补上 Android 原生 Skija 库，解决 `ClassNotFoundException: org.jetbrains.skija.linux.LibraryFinder`。

Java 代码一行没改，走官方 Linux 通路。

### 下载

| 文件 | 说明 |
|---|---|
| `LeaderNextGen-android.jar` | **打好补丁的完整 mod**（69 MB），直接替换原 mod 装进启动器 |
| `libskija.so` | 裸原生库（17.3 MB），arm64-v8a / Android 21+ |
| `skija-android-0.93.6.jar` | 运行时 jar（6.8 MB），内含 `LibraryFinder` + `libskija.so` + `skija.version` |

### 校验

```
libskija.so                   3fb87743c3990b0fc49e9b32dfc719d568fbbcc1c8af6842475737e50bd92b77
skija-android-0.93.6.jar      8f06f702a162552296ac4c0ebef66e3777dcb9f5933b6df60ff3b5d0d9db5f9b
LeaderNextGen-android.jar     1638fe5ac34d21b59a96449d9f7511554f2c87b842ba5b31e2d39b802cccf79c
```

### 用法

最省事：把 `LeaderNextGen-android.jar` 丢进 mods 目录，删掉原来的 `LeaderNextGen-0.1 (2).jar`。

保留了 `skija-windows`，所以桌面端照样能跑，同一份 jar 通用。

想自己再打一遍补丁：

```bash
bash patch_mod.sh 原mod.jar 输出.jar                     # 保留 skija-windows
bash patch_mod.sh 原mod.jar 输出.jar --strip-windows     # 只要 Android 体积
```

### 验证过的东西

**JNI 覆盖度**：拿真 `skija-shared-0.93.6.jar` 里 808 个 native 声明逐个比对，.so 导出 792 个。真正缺的 5 个（Metal×2 / D3D×2 / MTKView / Bitmap volatile）官方 `skija.dll` 里同样没有。与官方桌面版符号表完全对齐，只差两个 Windows 专用的 `_nMakeDirect3D`。

另外补了 4 个 0.93.6 新增、0.93.0 源码里没有的符号（`resources.*` 三个 Provider 的 `_nMake` 和 `skottie.AnimationBuilder._nSetResourceProvider`），否则碰到 Lottie 动画会 `UnsatisfiedLinkError`。

**符号完整性**：319 个未定义符号全部落在 bionic 的 8 个 stub 里，零未解析。

**依赖**：`NEEDED` 只有 libandroid/liblog/libEGL/libGLESv2/libm/libdl/libjnigraphics/libc，没有 `libc++_shared.so`（libc++ 静态链进去了），不会和别的 so 打架。

**对齐**：所有 LOAD 段 0x4000，满足 Android 15+ 的 16 KB 页要求。

**ICU**：`icudt69_dat` 已静态链进 .so，不需要像 Windows 版那样额外塞 `icudtl.dat`。

**字体**：`libskia.a` 里含 `SkFontMgr_New_Android`，走系统 `/system/etc/fonts.xml`，中文能正常出字。

**加载链路**：在 Linux/aarch64 上实测（`Platform.CURRENT = LINUX`，与 Android 同分支）走通 `LibraryFinder` → `JNI_OnLoad` → `_nAfterLoad` → `load() OK`。

### 关键坑：JNI_OnLoad 版本号

`platform/cc/impl/Library.cc` 原本返回 `JNI_VERSION_1_8`。**Android 的 ART 只认 1.2 / 1.4 / 1.6**，返回 1.8 会直接 `UnsatisfiedLinkError: JNI_OnLoad returned bad version`，`.so` 根本加载不上。已改成按平台取值，反汇编确认现在返回 `0x00010006`。

### 构建方法

本机是 aarch64 Debian，NDK 自带的 x86_64 clang 跑不了，所以用系统 `clang++-19` 直接交叉编译，NDK 只当 sysroot / libc++ 来源：

```bash
clang++-19 --target=aarch64-linux-android21 --sysroot=$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot ...
```

- Skia 用预编译 `skia-android-arm64.zip`（m93）
- skija 用 0.93.0 源码的 `platform/cc`（71 个 .cc 全部编译通过）
- 必须 `-nostdlib++`（否则拖进 `libc++_shared.so`）、`-Wl,--start-group` 包静态库、显式链 `libunwind.a` 和 `libclang_rt.builtins-aarch64-android.a`，再用空 `libgcc.a` 骗过驱动默认的 `-lgcc`
- 补 `-Wl,-z,max-page-size=16384`

### 已知限制

- **只出 arm64-v8a**。armeabi-v7a / x86_64 得换预编译 Skia 重来。
- **没有 Vulkan/Graphite**，走 GL 路径（mod 用的就是 `DirectContext.makeGL()`）。
- mod 本身能不能在 Android 上跑，还取决于启动器的 LWJGL/GL 转译，不在本库范围内。
