# Skija for Android (arm64-v8a) — 0.93.6

给 `LeaderNextGen-0.1.jar`（Fabric mod，用 Skija 做 UI）补上 **Android 版 Skija 原生库**。

产物已经全部编好、验证过，不用你自己跑 Skia 构建。

---

## 1. 问题

mod 的 `META-INF/jars/` 里内嵌了：

```
skija-shared-0.93.6.jar     <- 纯 Java API
skija-windows-0.93.6.jar    <- 只有 skija.dll + icudtl.dat
```

`skija-shared` 的 `org.jetbrains.skija.impl.Platform` 只枚举四个平台
（`WINDOWS / LINUX / MACOS_X64 / MACOS_ARM64`），**没有 ANDROID**。
判定逻辑是「`os.name` 不含 mac/darwin/windows 就当 LINUX」，Android 上 `os.name = "Linux"`，
所以走 LINUX 分支，要这三样东西：

| 需要 | 原 jar 里 |
|---|---|
| `org.jetbrains.skija.linux.LibraryFinder` 类 | ❌ 没有（`ClassNotFoundException`）|
| `/org/jetbrains/skija/linux/skija.version` | ❌ 没有 |
| `/org/jetbrains/skija/linux/libskija.so` | ❌ 只有 `skija.dll` |

**结论：Java 一行都不用改，只要补一个 arm64 的 `libskija.so` + 那个占位类，走官方 Linux 通路。**

---

## 2. 产物

| 文件 | 说明 |
|---|---|
| `skija-android-0.93.6.jar` | 6.4 MB。内嵌 `LibraryFinder.class` + `libskija.so`(17.3 MB) + `skija.version` + `fabric.mod.json`，可直接塞进 mod |
| `mod/LeaderNextGen-android.jar` | **打好补丁的完整 mod**，69 MB，直接替换原 mod 装进启动器即可 |
| `out_android/libskija.so` | 裸 .so，17,339,520 字节，`aarch64` / Android 21+ / 16 KB 对齐 / 无 TEXTREL |
| `patch_mod.sh` | 一键把 mod 里的 `skija-windows` 换成上面的 jar，并改 `fabric.mod.json` |
| `0001-android-jni-version.patch` | 唯一一处源码改动（见 §5） |

指纹：

```
libskija.so             sha256 3fb87743c3990b0fc49e9b32dfc719d568fbbcc1c8af6842475737e50bd92b77
skija-android-0.93.6.jar sha256 8f06f702a162552296ac4c0ebef66e3777dcb9f5933b6df60ff3b5d0d9db5f9b
mod/LeaderNextGen-android.jar  sha256 1638fe5ac34d21b59a96449d9f7511554f2c87b842ba5b31e2d39b802cccf79c
```

---

## 3. 怎么用

**最省事**：直接把 `mod/LeaderNextGen-android.jar` 丢进启动器的 mods 目录，删掉原来的
`LeaderNextGen-0.1 (2).jar`。

想自己再打一遍：

```bash
bash patch_mod.sh 原mod.jar 输出.jar            # 保留 skija-windows，桌面端照样能跑
bash patch_mod.sh 原mod.jar 输出.jar --strip-windows   # 只要 Android 体积
```

脚本做的事：解包 → 放入 `skija-linux-0.93.6.jar` → 改 `fabric.mod.json` 的 `jars` 数组
→ 重打包 → 12 项自检。

自检项（在真 mod 上实测 12/12 通过）：内嵌 jar 存在 / skija-windows 保留 / 内嵌 jar 可读出 /
含 `libskija.so` / 含 `LibraryFinder` / 含 `skija.version` / skija-shared 仍在 /
json 已含 skija-linux / json 保留 skija-shared / zip 完整性 / MANIFEST 保留 / zip 头正常。

装进 PojavLauncher 之类之后，日志里应该能看到 `Loading .../skija_0.93.6/libskija.so`。

---

## 4. 验证过的东西

**JNI 覆盖度**：拿真 `skija-shared-0.93.6.jar` 里 808 个 native 声明逐个比对，.so 导出 792 个。
差的 16 个里，11 个是 `_nativeEquals`（普通 Java 方法，名字里带 native 被误抓），
真正缺的 5 个（Metal×2 / D3D×2 / MTKView / Bitmap volatile）**官方 skija.dll 里同样没有**。
→ 与官方桌面版符号表完全对齐，只差两个 Windows 专用的 `_nMakeDirect3D`。

另外补了 4 个 0.93.6 新增、0.93.0 源码里没有的符号（`resources.*` 三个 Provider 的 `_nMake`
和 `skottie.AnimationBuilder._nSetResourceProvider`，见 `extra/Resources.cc`），否则碰到
Lottie 动画会 `UnsatisfiedLinkError`。

**符号完整性**：319 个未定义符号全部落在 bionic 的 8 个 stub 里（libc/libm/libdl/liblog/
libandroid/libEGL/libGLESv2/libjnigraphics），**零未解析**。

**依赖**：`NEEDED` 只有 libandroid/liblog/libEGL/libGLESv2/libm/libdl/libjnigraphics/libc，
**没有 libc++_shared.so**（libc++ 静态链进去了），不会和别的 so 打架。

**对齐**：所有 LOAD 段 0x4000，满足 Android 15+ 的 16 KB 页要求。

**ICU**：`icudt69_dat` 已静态链进 .so（`R icudt69_dat` 在符号表里），
所以**不需要**像 Windows 版那样额外塞 `icudtl.dat`。

**字体**：`libskia.a` 里含 `SkFontMgr_New_Android`，`SkFontMgr::Factory()` 在 Android 上
走系统 `/system/etc/fonts.xml`，中文能正常出字。

---

## 5. 唯一一处源码改动（关键坑）

`platform/cc/impl/Library.cc` 的 `JNI_OnLoad` 原本返回 `JNI_VERSION_1_8`：

```c
JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM* vm, void* reserved) {
    ...
    return JNI_VERSION_1_8;
}
```

**Android 的 ART 只认 1.2 / 1.4 / 1.6**，返回 1.8 会直接
`UnsatisfiedLinkError: JNI_OnLoad returned bad version`，`.so` 根本加载不上。
已改成按平台取值（见 `0001-android-jni-version.patch`），反汇编确认现在返回 `0x00010006`。

---

## 6. 构建方法（想重编的话）

本机是 **aarch64 Debian**，NDK 自带的 x86_64 clang 跑不了（`cannot execute`）。
所以用**系统 `clang++-19` 直接交叉编译**，NDK 只当 sysroot / libc++ 来源：

```bash
clang++-19 --target=aarch64-linux-android21 --sysroot=$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot ...
```

- Skia 用预编译的 `skia-android-arm64.zip`（m93，含 libskia/libskparagraph/libsvg/libskottie 等 20 个 .a）
- skija 用 0.93.0 源码的 `platform/cc`（71 个 .cc，全部编译通过，无 error）
- 链接必须加 `-nostdlib++`（否则会拖进 `libc++_shared.so`）、
  `-Wl,--start-group` 包住静态库、显式链 NDK 的 `libunwind.a` 和 `libclang_rt.builtins-aarch64-android.a`，
  再用一个空的 `libgcc.a` 骗过驱动默认的 `-lgcc`
- 补 `-Wl,-z,max-page-size=16384` 满足 Android 15+

---

## 7. 已知限制

- **只出 arm64-v8a**。要 armeabi-v7a / x86_64 得换预编译 Skia 重来。
- **没有 Vulkan/Graphite**，走 GL 路径（mod 用的就是 `DirectContext.makeGL()`）。
- **`os.arch` 若报 `aarch64` 以外的值不影响**：`Platform` 只在 mac 分支看 `os.arch`。
- mod 本身能不能在 Android 上跑，还取决于 PojavLauncher 的 LWJGL/GL 转译，
  这部分不在本库范围内。
