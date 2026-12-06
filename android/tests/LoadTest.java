import org.jetbrains.skija.impl.Platform;
public class LoadTest {
  public static void main(String[] a) throws Exception {
    System.out.println("Platform.CURRENT = " + Platform.CURRENT);
    System.out.println("os.name=" + System.getProperty("os.name") + " os.arch=" + System.getProperty("os.arch"));
    System.out.println("tmpdir(before) = " + System.getProperty("java.io.tmpdir"));
    Class.forName("org.jetbrains.skija.impl.Library");
    System.out.println("Library._resourcePath = " + org.jetbrains.skija.impl.Library._resourcePath);
    System.out.println("Library._nativeLibraryClass = " + org.jetbrains.skija.impl.Library._nativeLibraryClass);
    org.jetbrains.skija.impl.Library.load();
    System.out.println("load() OK, _loaded=" + org.jetbrains.skija.impl.Library._loaded);
  }
}
