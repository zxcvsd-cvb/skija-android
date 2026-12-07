## v3 — 修掉 Android 上 `DirectContext.makeGL()` 返回 nullptr 的崩溃

上一版在手机上启动即崩：

```
java.lang.RuntimeException: Can't wrap nullptr
  at org.jetbrains.skija.impl.Native.<init>(Native.java:13)
  at org.jetbrains.skija.DirectContext.<init>(DirectContext.java:110)
  at org.jetbrains.skija.DirectContext.makeGL(DirectContext.java:13)
  at cn.leader.ui.skia.Skia.initSkia(Skia.java:48)
```

原生库其实加载成功了（没有 `UnsatisfiedLinkError`），死在 `makeGL()`。

### 根因

预编译的 `libskia.a` 是 EGL 配置，`GrGLMakeNativeInterface()` 静态依赖**系统**
`libEGL.so` / `libGLESv2.so` 的 `eglGetCurrentDisplay` / `eglGetProcAddress`。
但 FCL 的 GL 上下文由它自己的 `libMobileGL.so`（EGL）和
`libSimpleFPEWrapper.so`（GL 入口）提供：

```
SFPEW_EGL=/data/app/.../libMobileGL.so
SDL_OPENGL_LIBRARY=.../libSimpleFPEWrapper.so
MOBILEGL_BACKEND_TYPE=DirectVulkan
```

系统 libEGL 在渲染线程上没有当前上下文 → 函数指针全空 →
`GrDirectContext::MakeGL()` 返回 nullptr → `Can't wrap nullptr`。

### 修复

新增 `DirectContext_android.cc`，在 native 层替换 `DirectContext._nMakeGL`：

1. 按 launcher 环境变量定位**真正在用**的库
   - EGL：`SFPEW_EGL` → `SDL_EGL_LIBRARY` → `POJAVEXEC_EGL` → `libMobileGL.so` → `libEGL.so`
   - GL ：`SDL_OPENGL_LIBRARY` → `POJAVEXEC_GL` → `libSimpleFPEWrapper.so` → `libGLESv2.so`
2. 用 `GrGLMakeAssembledInterface` / `...GLESInterface` / `...GLInterface` 在这些库上重建 `GrGLInterface`
3. 解析顺序：dlsym 游戏实际用的 GL 库 → `eglGetProcAddress` → 原生回落
4. 日志打到 tag `skija-gl` **和 stderr**（会进 FCL 日志），下次出问题一眼能定位

同时修了 `patch_mod.sh`：`--strip-windows` 原先会把 `skija-shared-0.93.6.jar`
一起删掉（那里面有全部 Java API），现在 shared 无条件保留。

### 产物

| 文件 | 大小 | sha256 |
|---|---|---|
| `LeaderNextGen-android.jar` | 60,419,190 B | `ea12a16939944eb6a5ecdf70790b45f76ec8a0a9d41a6b88501f0d384fc99acf` |
| `skija-android-0.93.6.jar` | 6,758,984 B | `a2b8018aadfcce8bcce0241717b6d57aa0103a8cecf50a8000c98dfdf50c6138` |
| `libskija.so` | 17,345,208 B | `164e0c8ef9401855b96a60a85d72e6f1fb901d0b7aeb609086e70480cb6c6efb` |

### 构建环境

- 系统 `clang++-19` 交叉编译，`--target=aarch64-linux-android21`，NDK r23c 只当 sysroot
  （NDK 自带 clang 是 x86_64 的，arm64 宿主机跑不起来）
- `-nostdlib++` + 显式链接 `libc++_static.a` / `libc++abi.a` / `libunwind.a` → 不依赖 `libc++_shared.so`
- `JNI_OnLoad` 在 Android 上返回 `JNI_VERSION_1_6`（Android 不认 1.8）
- `-Wl,-z,max-page-size=16384`，4 个 LOAD 段 0x4000 对齐（Android 15+ 要求）
- 792 个 `Java_org_jetbrains_skija*` JNI 导出；未定义符号对 bionic stub 零未解析
