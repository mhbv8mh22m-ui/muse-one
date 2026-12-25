package dalvik.system;

/** JVM 垫片：Android 的 Dex 类加载器在 JVM 上没有对应物。
 *  只保证类存在、反射枚举方法不炸（Init 类的方法签名里
 *  带 DexClassLoader，缺这个类时 getMethod 直接
 *  NoClassDefFoundError，Init.init 静默失败、context 为空，
 *  后面整排 Guard 源报 ExceptionInInitializerError）。
 *  真要加载 dex 的加固包在网关 prepare 阶段就被识别拦截。 */
public class BaseDexClassLoader extends ClassLoader {
    public BaseDexClassLoader(String dexPath, String optimizedDirectory,
                              String librarySearchPath, ClassLoader parent) {
        super(parent);
    }
    public String findLibrary(String name) { return null; }
}
