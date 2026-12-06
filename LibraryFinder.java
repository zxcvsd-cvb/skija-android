package org.jetbrains.skija.linux;

import java.io.File;
import java.util.ArrayList;
import java.util.List;

/**
 * Android 版 Skija 的 LibraryFinder。
 *
 * <p>背景：org.jetbrains.skija.impl.Library 的静态初始化顺序是
 *
 * <pre>
 *   Class.forName("org.jetbrains.skija.linux.LibraryFinder");  // 先
 *   _resourcePath = "/org/jetbrains/skija/linux/";             // 后
 * </pre>
 *
 * 而 Platform.CURRENT 的判定是「os.name 不含 mac / darwin / windows 即为 LINUX」。
 * Android 的 os.name 就是 "Linux"，因此 Skija 会自动走 Linux 分支，
 * 只需要 classpath 上存在：
 *
 * <pre>
 *   /org/jetbrains/skija/linux/LibraryFinder.class
 *   /org/jetbrains/skija/linux/skija.version
 *   /org/jetbrains/skija/linux/libskija.so
 * </pre>
 *
 * <p>本类干两件事：
 *
 * <ol>
 *   <li>让上面的 Class.forName 不抛 ClassNotFoundException；
 *   <li>在 Library 设置 _resourcePath 之前，先把 java.io.tmpdir 指到一个可写目录。
 * </ol>
 *
 * <p>第 2 点很关键。Library.load() 会做：
 *
 * <pre>
 *   File dir = new File(System.getProperty("java.io.tmpdir"), "skija_" + version);
 *   Files.copy(resourceStream, dir.toPath(), REPLACE_EXISTING);
 *   System.load(dir.getAbsolutePath());
 * </pre>
 *
 * 而 Android 上默认的 java.io.tmpdir 常常是 /data/local/tmp 或 /tmp（应用不可写）。
 *
 * <h3>为什么探测方式是「真写一个文件」而不是 mkdirs()</h3>
 *
 * mkdirs() 返回 true 不代表能写文件（权限、只读挂载、SELinux 都可能拦住后续写入）。
 * 所以必须实际 createTempFile + 删除，才算通过。
 *
 * <h3>为什么优先 /data/data/<pkg>/cache</h3>
 *
 * Android 上唯一「一定可写」的地方就是应用自己沙箱内的 cache/files 目录。
 * user.home 在 Android 上通常是 "/"，"/tmp" 往往不存在或只读，都不可靠。
 */
public final class LibraryFinder {

    private LibraryFinder() {
    }

    static {
        ensureWritableTmpDir();
    }

    private static void ensureWritableTmpDir() {
        // 已经可写就不用动
        if (isReallyWritable(System.getProperty("java.io.tmpdir"))) {
            return;
        }

        List<String> candidates = new ArrayList<String>();

        // 1) 应用私有 cache 目录（Android 上最可靠）
        String pkg = guessPackage();
        if (pkg != null && pkg.length() > 0) {
            candidates.add("/data/data/" + pkg + "/cache");
            candidates.add("/data/user/0/" + pkg + "/cache");
        }

        // 2) Android 标准临时目录（部分 ROM 对 app 可写）
        candidates.add("/data/local/tmp");

        // 3) 环境变量 / 系统属性
        String env = System.getenv("TMPDIR");
        if (env != null && env.length() > 0) {
            candidates.add(env);
        }
        candidates.add(System.getProperty("user.home"));
        candidates.add(System.getProperty("java.io.tmpdir"));

        // 4) 兜底
        candidates.add("/tmp");
        candidates.add(".");

        for (int i = 0; i < candidates.size(); i++) {
            String candidate = candidates.get(i);
            if (!isReallyWritable(candidate)) {
                continue;
            }
            System.setProperty("java.io.tmpdir", candidate);
            System.out.println("[skija-android] java.io.tmpdir -> " + candidate);
            return;
        }

        System.err.println("[skija-android] WARNING: 找不到可写的 java.io.tmpdir。"
                + "请用 -Djava.io.tmpdir=<可写目录> 启动，"
                + "否则 libskija.so 无法解压加载。");
    }

    /**
     * 猜当前 Android 包名（用于构造 /data/data/&lt;pkg&gt;/cache）。
     *
     * <p>用反射，避免桌面 JVM 上编译期依赖 android.* 类。
     */
    private static String guessPackage() {
        try {
            Class<?> at = Class.forName("android.app.ActivityThread");
            Object app = at.getMethod("currentApplication").invoke(null);
            if (app == null) {
                return null;
            }
            Object name = app.getClass().getMethod("getPackageName").invoke(app);
            return name instanceof String ? (String) name : null;
        } catch (Throwable ignored) {
            return null;
        }
    }

    /**
     * 真正尝试写一个文件再删掉。只有这一步成功，才认为目录可写。
     */
    private static boolean isReallyWritable(String dir) {
        if (dir == null || dir.length() == 0) {
            return false;
        }
        File d = new File(dir);
        try {
            if (!d.isDirectory()) {
                // mkdirs 失败就判不可写；成功也还要继续真写文件确认
                if (!d.mkdirs() && !d.isDirectory()) {
                    return false;
                }
            }
            File probe = File.createTempFile("skija", ".probe", d);
            boolean ok = probe.isFile();
            //noinspection ResultOfMethodCallIgnored
            probe.delete();
            return ok;
        } catch (Throwable t) {
            return false;
        }
    }
}