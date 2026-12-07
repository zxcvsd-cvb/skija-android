package org.jetbrains.skija.linux;

import java.io.File;
import java.io.InputStream;
import java.net.URL;
import java.net.URLConnection;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;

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
 *
 * <p>这个类本身不提供任何方法，唯一作用是让上面那行 {@code Class.forName} 成功，
 * 并在 {@code Library.load()} 之前把环境收拾干净。静态块里干三件事：
 *
 * <ol>
 *   <li>修 {@code java.io.tmpdir}：Android 上它常常指向 {@code /tmp} 这种不可写
 *       路径，解压就会失败。
 *   <li><b>清掉过期的解压缓存</b>：{@code Library._extract()} 的逻辑是
 *       {@code if (!file.exists())} 才拷贝，所以一旦某个旧版 .so 躺在
 *       {@code skija_<version>/} 里，换新 jar 也永远加载那一份旧的。这里比对
 *       资源里 .so 的大小和缓存文件的大小，不一致就删掉，逼它重新解压。
 *   <li>把这两个尺寸打到 {@code System.out}，出问题时在启动器日志里能直接看到
 *       到底加载的是哪一份。
 * </ol>
 */
public class LibraryFinder {

    private static final String RESOURCE = "/org/jetbrains/skija/linux/";
    private static final String LIB_NAME = "libskija.so";

    static {
        ensureWritableTmpDir();
        refreshNativeCache();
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

    /**
     * 让 {@code java.io.tmpdir/skija_<version>/libskija.so} 与 jar 里那一份一致。
     * {@code Library.load()} 只在文件不存在时才解压，所以这里负责把「存在但过期」
     * 的那份清掉。
     */
    private static void refreshNativeCache() {
        try {
            String version = readText(RESOURCE + "skija.version");
            String tmp = System.getProperty("java.io.tmpdir");
            if (version == null || tmp == null)
                return;

            File tmpRoot = new File(tmp);
            long bundled = resourceSize(RESOURCE + LIB_NAME);
            File cacheDir = new File(tmpRoot, "skija_" + version);
            File cached = new File(cacheDir, LIB_NAME);

            say("[skija-gl-java] bundled " + LIB_NAME + " = " + bundled + " B, cache = " + cached
                    + (cached.exists() ? " (" + cached.length() + " B)" : " (absent)"));

            // 1) 当前版本目录里的那份如果尺寸对不上，删掉重解压。
            if (cached.exists() && bundled > 0 && cached.length() != bundled) {
                say("[skija-gl-java] stale cache (" + cached.length() + " != " + bundled
                        + "), deleting " + cached);
                if (!cached.delete())
                    say("[skija-gl-java] could not delete stale cache, continuing anyway");
            }

            // 2) 顺手清掉其它版本的旧目录，别让它们一直堆在 tmpdir 里。
            File[] kids = tmpRoot.listFiles();
            if (kids != null) {
                String keep = "skija_" + version;
                for (File f : kids) {
                    String n = f.getName();
                    if (!f.isDirectory() || !n.startsWith("skija_") || n.equals(keep))
                        continue;
                    say("[skija-gl-java] removing obsolete cache dir " + f);
                    deleteRecursively(f);
                }
            }
        } catch (Throwable t) {
            say("[skija-gl-java] cache refresh failed: " + t);
        }
    }

    /**
     * 直接把 jar 里的那份 .so 拷到缓存目录，绕开 {@code _extract} 的「存在就跳过」。
     * 正常情况下 {@link #refreshNativeCache()} 已经把旧文件删掉了，这个方法用不上，
     * 但缓存目录不可写 / 删不掉时它能救一次。
     */
    private static void forceExtract(String tmp, String version) {
        try {
            URL url = LibraryFinder.class.getResource(RESOURCE + LIB_NAME);
            if (url == null)
                return;
            File dir = new File(tmp, "skija_" + version);
            if (!dir.isDirectory() && !dir.mkdirs())
                return;
            File out = new File(dir, LIB_NAME);
            try (InputStream is = url.openStream()) {
                Files.copy(is, out.toPath(), StandardCopyOption.REPLACE_EXISTING);
            }
            say("[skija-gl-java] force-extracted " + LIB_NAME + " (" + out.length() + " B) to " + out);
        } catch (Throwable t) {
            say("[skija-gl-java] force extract failed: " + t);
        }
    }

    private static long resourceSize(String path) {
        try {
            URL url = LibraryFinder.class.getResource(path);
            if (url == null)
                return -1;
            URLConnection c = url.openConnection();
            long n = c.getContentLengthLong();
            if (n > 0)
                return n;
            try (InputStream is = url.openStream()) {
                long total = 0;
                byte[] buf = new byte[8192];
                int r;
                while ((r = is.read(buf)) > 0)
                    total += r;
                return total;
            }
        } catch (Throwable t) {
            return -1;
        }
    }

    private static String readText(String path) {
        try {
            URL url = LibraryFinder.class.getResource(path);
            if (url == null)
                return null;
            try (InputStream is = url.openStream()) {
                byte[] b = new byte[256];
                int n = is.read(b);
                if (n <= 0)
                    return null;
                return new String(b, 0, n).trim();
            }
        } catch (Throwable t) {
            return null;
        }
    }

    private static void deleteRecursively(File f) {
        try {
            File[] kids = f.listFiles();
            if (kids != null)
                for (File k : kids)
                    deleteRecursively(k);
            f.delete();
        } catch (Throwable ignored) {
        }
    }

    private static void say(String msg) {
        try {
            System.out.println(msg);
            System.out.flush();
        } catch (Throwable ignored) {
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
