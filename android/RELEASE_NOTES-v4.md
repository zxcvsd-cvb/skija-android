# v4 —— 修掉「换了新 jar 还在跑旧 .so」

## 症状

装完 v3 之后启动游戏，**还是**同一个崩溃：

```
java.lang.RuntimeException: Can't wrap nullptr
	at org.jetbrains.skija.impl.Native.<init>(Native.java:13)
	at org.jetbrains.skija.DirectContext.<init>(DirectContext.java:110)
	at org.jetbrains.skija.DirectContext.makeGL(DirectContext.java:13)
	at cn.leader.ui.skia.Skia.initSkia(Skia.java:48)
```

而且日志里**一行 `[skija-gl]` 都没有**。v3 的 GL 桥接是会打印日志的，一条都没有，
说明日志不是在 GL 桥接里丢的——是 v3 的原生库根本没被加载。

## 原因

skija 的 `org.jetbrains.skija.impl.Library` 解压原生库的逻辑是：

```java
File file = new File(tempDir, fileName);
if (!file.exists()) {          // ← 关键
    ...Files.copy(is, file.toPath(), REPLACE_EXISTING);
}
```

`tempDir` 是 `java.io.tmpdir/skija_<skija.version 的内容>`。

于是：第一次跑 v1 的时候，v1 的 `libskija.so`（17,326,080 B）被解压进
`skija_0.93.6/` 并且**再也不会被覆盖**。后面换成 v3 的 jar，版本号还是
`0.93.6`，目录还是同一个，`file.exists()` 为真 → 直接 `System.load()` 那份
旧的一代 .so。旧的那份没有 GL 桥接、也没有正确的 `JNI_OnLoad`。

## 修法

`LibraryFinder` 的静态块在 `Library.load()` 之前做三件事：

1. 读 jar 里 `libskija.so` 的真实大小，和缓存里的那份比对；**大小不一致就删掉**，
   逼 `Library._extract()` 重新解压。
2. 把 `skija.version` 从 `0.93.6` 改成 `0.93.6-android-v4`，缓存目录直接换新的。
3. 顺手删掉 tmpdir 下其它 `skija_*` 旧目录，别让它们堆着。

静态块全程不能抛异常（抛了 `Library.<clinit>` 整个失败），所以任何一步出错都
只是安静跳过。

同时加了 Java 侧的日志，前缀 `[skija-gl-java]`：

```
[skija-gl-java] bundled libskija.so = 17345208 B, cache = /data/.../cache/skija_0.93.6-android-v4/libskija.so (absent)
```

下次再出问题，看这一行就知道加载的是哪一份。

## 怎么验

装上 jar 后启动，日志里应该出现：

```
[skija-gl-java] bundled libskija.so = 17345208 B, cache = .../skija_0.93.6-android-v4/libskija.so (absent)
[skija-gl] egl=... gl=... eglGetProcAddress=...
[skija-gl] GL_VERSION = ...
[skija-gl] GrDirectContext::MakeGL -> 0x...
```

第二、三行来自原生库（走 stderr）。如果只有第一行没有后三行，说明原生库还是旧的，
清一下启动器的应用缓存再试。
