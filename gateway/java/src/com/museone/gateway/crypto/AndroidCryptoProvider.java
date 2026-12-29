package com.museone.gateway.crypto;

import java.security.Provider;
import java.security.Security;

/**
 * 把 Android 独有的 PKCS7Padding 变换注册进 JVM，
 * 对应实现见 {@link Pkcs7CipherSpi}。
 */
public final class AndroidCryptoProvider extends Provider {

    private static final String NAME = "MuseAndroidCrypto";

    private AndroidCryptoProvider() {
        super(NAME, "1.0", "Android 兼容的 PKCS7Padding 变换");
        put("Cipher.AES/ECB/PKCS7Padding", Pkcs7CipherSpi.AesEcb.class.getName());
        put("Cipher.AES/CBC/PKCS7Padding", Pkcs7CipherSpi.AesCbc.class.getName());
        put("Cipher.AES/CFB/PKCS7Padding", Pkcs7CipherSpi.AesCfb.class.getName());
        put("Cipher.AES/OFB/PKCS7Padding", Pkcs7CipherSpi.AesOfb.class.getName());
        put("Cipher.AES/CTR/PKCS7Padding", Pkcs7CipherSpi.AesCtr.class.getName());
        put("Cipher.DESede/CBC/PKCS7Padding", Pkcs7CipherSpi.DesEdeCbc.class.getName());
        put("Cipher.DESede/ECB/PKCS7Padding", Pkcs7CipherSpi.DesEdeEcb.class.getName());
        put("Cipher.DES/CBC/PKCS7Padding", Pkcs7CipherSpi.DesCbc.class.getName());
        put("Cipher.DES/ECB/PKCS7Padding", Pkcs7CipherSpi.DesEcb.class.getName());
    }

    /** 幂等安装，重复调用不会加多个 Provider。 */
    public static void install() {
        try {
            if (Security.getProvider(NAME) == null) {
                Security.addProvider(new AndroidCryptoProvider());
            }
        } catch (Throwable ignored) {
        }
    }
}
