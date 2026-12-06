import java.io.File;

/**
 * 验证 LibraryFinder 在 Library 加载 .so 之前把 java.io.tmpdir 修好。
 *
 * <p>用法：进程启动时就用 -Djava.io.tmpdir=&lt;不可写路径&gt; 指一个坏目录，
 * 然后触发 Class.forName，看 tmpdir 是否被纠正。
 *
 * <pre>
 *   java -Djava.io.tmpdir=/proc/self/fd -cp classes LibraryFinderTest
 * </pre>
 *
 * 注意：**不要**在 main 里覆盖 tmpdir，那样测的就是自己设的值，没有意义。
 */
public final class LibraryFinderTest {

    public static void main(String[] args) throws Exception {
        String before = System.getProperty("java.io.tmpdir");
        System.out.println("[test] 启动时 java.io.tmpdir = " + before);

        // 这一步就是 Library.<clinit> 干的事：触发 LibraryFinder 的静态块
        Class<?> finder = Class.forName("org.jetbrains.skija.linux.LibraryFinder");
        System.out.println("[test] Class.forName 成功: " + finder.getName());

        String after = System.getProperty("java.io.tmpdir");
        System.out.println("[test] 触发后 java.io.tmpdir = " + after);

        if (before != null && before.equals(after)) {
            // 如果原目录本来就可写，不改是正确行为
            if (isWritable(after)) {
                System.out.println("[test] 原 tmpdir 本就可写，未改动属于正确行为");
            } else {
                throw new AssertionError("tmpdir 不可写但也没有被修正！");
            }
        }

        if (!isWritable(after)) {
            throw new AssertionError("修正后的 tmpdir 仍不可写: " + after);
        }

        // 模拟 Library.load() 的第 4~6 步：建 skija_<version> 目录并写入 .so
        File dir = new File(after, "skija_0.93.6");
        if (!dir.isDirectory() && !dir.mkdirs() && !dir.isDirectory()) {
            throw new AssertionError("无法创建 " + dir);
        }
        File so = new File(dir, "libskija.so");
        java.io.InputStream in = LibraryFinderTest.class.getResourceAsStream("/fake.so");
        if (in == null) {
            throw new AssertionError("测试资源 /fake.so 缺失");
        }
        try {
            java.nio.file.Files.copy(in, so.toPath(),
                    java.nio.file.StandardCopyOption.REPLACE_EXISTING);
        } finally {
            in.close();
        }
        System.out.println("[test] 写出 .so 成功: " + so + " (" + so.length() + " bytes)");

        if (so.length() <= 0) {
            throw new AssertionError(".so 写入为空");
        }

        System.out.println("[test] === PASS ===");
    }

    private static boolean isWritable(String dir) {
        if (dir == null || dir.length() == 0) {
            return false;
        }
        try {
            File d = new File(dir);
            if (!d.isDirectory()) {
                return false;
            }
            File p = File.createTempFile("check", ".x", d);
            boolean ok = p.isFile();
            //noinspection ResultOfMethodCallIgnored
            p.delete();
            return ok;
        } catch (Throwable t) {
            return false;
        }
    }
}