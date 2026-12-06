package org.jetbrains.skija.linux;

import java.io.File;

/**
 * Android 上的 skija 原生库定位类。
 *
 * <p>skija-shared 的 {@code org.jetbrains.skija.impl.Library} 在静态块里按
 * {@code Platform.CURRENT} 选分支；Android 的 {@code os.name} 是 "Linux"，
 * 于是命中 LINUX 分支，执行：
 *
 * <pre>
 *   Class.forName("org.jetbrains.skija.linux.LibraryFinder");
 *   _resourcePath = "/org/jetbrains/skija/linux/";
 * </pre>
 *
 * <p>随后 {@code Library.load()} 会把 {@code libskija.so} 解压到
 * {@code java.io.tmpdir/skija_<version>/} 再 {@code System.load()}。
 * 这个类本身不提供任何方法，唯一作用是让上面那行 {@code Class.forName} 成功。
 *
 * <p>静态块里顺带修一下 {@code java.io.tmpdir}：Android 上它常常指向
 * {@code /tmp} 这种不可写路径，解压就会失败。{@code Class.forName} 默认会
 * 初始化类，所以这段代码一定在 {@code Library.load()} 读 tmpdir 之前跑完。
 */
public class LibraryFinder {

    static {
        ensureWritableTmpDir();
    }

    private LibraryFinder() {
    }

    private static void ensureWritableTmpDir() {
        try {
            if (isUsable(System.getProperty("java.io.tmpdir")))
                return;

            String[] candidates = {
                System.getenv("TMPDIR"),
                "/data/local/tmp",
                System.getProperty("user.home"),
                System.getProperty("user.dir"),
            };
            for (String c : candidates) {
                if (isUsable(c)) {
                    System.setProperty("java.io.tmpdir", c);
                    return;
                }
            }

            String home = System.getProperty("user.home");
            if (home != null) {
                File f = new File(home, ".skija-tmp");
                if ((f.isDirectory() || f.mkdirs()) && isUsable(f.getAbsolutePath()))
                    System.setProperty("java.io.tmpdir", f.getAbsolutePath());
            }
        } catch (Throwable ignored) {
            // 静态块绝不能抛：抛了 Library.<clinit> 就整个失败。
        }
    }

    private static boolean isUsable(String path) {
        if (path == null || path.isEmpty())
            return false;
        try {
            File dir = new File(path);
            if (!dir.isDirectory() && !dir.mkdirs())
                return false;
            File probe = File.createTempFile("skija-probe", ".tmp", dir);
            return probe.delete();
        } catch (Throwable t) {
            return false;
        }
    }
}
