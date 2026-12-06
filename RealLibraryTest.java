/**
 * 用真实的 skija-shared 的 org.jetbrains.skija.impl.Library 跑一遍完整加载流程，
 * 验证我们补的 LibraryFinder + libskija.so 布局能被它接受。
 *
 * <p>运行：
 *
 * <pre>
 *   java -Djava.io.tmpdir=/proc/self/fd -cp shared.jar:cp RealLibraryTest
 * </pre>
 *
 * <p>期望：
 *
 * <ol>
 *   <li>static 块里的 Class.forName("...linux.LibraryFinder") 成功
 *   <li>_resourcePath = "/org/jetbrains/skija/linux/"
 *   <li>readResource(".../skija.version") 读出 "0.93.6"
 *   <li>load() 把 libskija.so 解压到 &lt;tmpdir&gt;/skija_0.93.6/
 *   <li>System.load 失败（假 ELF），无所谓
 * </ol>
 */
public final class RealLibraryTest {

    public static void main(String[] args) {
        try {
            System.out.println("[test] --- 1. 触发 Library 静态初始化 ---");
            Class<?> lib = Class.forName("org.jetbrains.skija.impl.Library");

            java.lang.reflect.Field fPath = lib.getDeclaredField("_resourcePath");
            fPath.setAccessible(true);
            String path = (String) fPath.get(null);
            System.out.println("[test] _resourcePath = " + path);

            java.lang.reflect.Field fCls = lib.getDeclaredField("_nativeLibraryClass");
            fCls.setAccessible(true);
            Class<?> cls = (Class<?>) fCls.get(null);
            System.out.println("[test] _nativeLibraryClass = " + cls);

            if (!"/org/jetbrains/skija/linux/".equals(path)) {
                throw new AssertionError("_resourcePath 不对: " + path);
            }
            if (cls == null) {
                throw new AssertionError("_nativeLibraryClass 为 null");
            }

            System.out.println("[test] --- 2. readResource(skija.version) ---");
            java.lang.reflect.Method readResource =
                    lib.getDeclaredMethod("readResource", String.class);
            readResource.setAccessible(true);
            Object version = readResource.invoke(null, path + "skija.version");
            System.out.println("[test] version = " + version);
            if (!"0.93.6".equals(version)) {
                throw new AssertionError("skija.version 读错: " + version);
            }

            System.out.println("[test] --- 3. getResource(libskija.so) ---");
            java.lang.reflect.Method getResource =
                    Class.class.getMethod("getResource", String.class);
            Object url = getResource.invoke(cls, path + "libskija.so");
            System.out.println("[test] url = " + url);
            if (url == null) {
                throw new AssertionError("找不到 libskija.so 资源");
            }

            System.out.println("[test] --- 4. 调 Library.load() ---");
            java.lang.reflect.Method load = lib.getDeclaredMethod("load");
            load.setAccessible(true);
            try {
                load.invoke(null);
                System.out.println("[test] load() 返回成功（假 ELF 不太可能）");
            } catch (java.lang.reflect.InvocationTargetException e) {
                Throwable c = e.getCause();
                System.out.println("[test] load() 抛异常（预期，因为 .so 是假的）: "
                        + c.getClass().getSimpleName() + ": " + c.getMessage());
            }

            System.out.println("[test] --- 5. 检查解压结果 ---");
            String tmp = System.getProperty("java.io.tmpdir");
            java.io.File dir = new java.io.File(tmp, "skija_0.93.6");
            System.out.println("[test] java.io.tmpdir = " + tmp);
            System.out.println("[test] dir            = " + dir);
            if (!dir.isDirectory()) {
                throw new AssertionError("Library 没把 .so 解压出来");
            }
            java.io.File so = new java.io.File(dir, "libskija.so");
            System.out.println("[test] .so exists = " + so.exists() + ", size = " + so.length());
            if (!so.exists() || so.length() <= 0) {
                throw new AssertionError(".so 没解压出来");
            }

            System.out.println("[test] === PASS: Library 已接受我们的 LibraryFinder + .so 布局 ===");

        } catch (Throwable t) {
            System.out.println("[test] FAIL: " + t);
            t.printStackTrace();
            System.exit(1);
        }
    }
}