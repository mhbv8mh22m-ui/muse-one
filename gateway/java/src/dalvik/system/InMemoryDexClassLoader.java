package dalvik.system;

import java.nio.ByteBuffer;

public class InMemoryDexClassLoader extends BaseDexClassLoader {
    public InMemoryDexClassLoader(ByteBuffer dexBuffer, ClassLoader parent) {
        super(null, null, null, parent);
    }
    public InMemoryDexClassLoader(ByteBuffer[] dexBuffers,
                                  ClassLoader parent) {
        super(null, null, null, parent);
    }
}
