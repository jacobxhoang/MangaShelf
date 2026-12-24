package android.os;

import xyz.nulldev.androidcompat.config.SystemConfigModule;
import xyz.nulldev.ts.config.ConfigManager;
import xyz.nulldev.ts.config.GlobalConfigManager;

/**
 * Replaces AndroidCompat's Build, whose device strings are all null. Extensions pass Build.MODEL and
 * the like to non-null parameters (a media server client's device name, user agents), and minified ones
 * null-check them, so a null failed with "Cannot invoke Object.getClass()". The values describe a
 * common phone. SDK_INT stays 0 as before, so extensions keep the code paths they take today.
 * Classes in host.jar replace library classes of the same name.
 */
public class Build {
    private static ConfigManager configManager = GlobalConfigManager.INSTANCE;
    private static SystemConfigModule configModule = configManager.module(SystemConfigModule.class);

    public static boolean IS_DEBUGGABLE = configModule.isDebuggable();

    public static final String BOARD = "shiba";
    public static final String BOOTLOADER = "ripcurrent-14.5-12057287";
    public static final String BRAND = "google";
    /** @deprecated */
    @Deprecated
    public static final String CPU_ABI = "arm64-v8a";
    /** @deprecated */
    @Deprecated
    public static final String CPU_ABI2 = "";
    public static final String DEVICE = "shiba";
    public static final String DISPLAY = "AP2A.240905.003";
    public static final String FINGERPRINT = "google/shiba/shiba:14/AP2A.240905.003/12231197:user/release-keys";
    public static final String HARDWARE = "shiba";
    public static final String HOST = "abfarm-release";
    public static final String ID = "AP2A.240905.003";
    public static final String MANUFACTURER = "Google";
    public static final String MODEL = "Pixel 8";
    public static final String PRODUCT = "shiba";
    /** @deprecated */
    @Deprecated
    public static final String RADIO = "unknown";
    public static final String SERIAL = "unknown";
    public static final String[] SUPPORTED_32_BIT_ABIS = new String[0];
    public static final String[] SUPPORTED_64_BIT_ABIS = {"arm64-v8a"};
    public static final String[] SUPPORTED_ABIS = {"arm64-v8a"};
    public static final String TAGS = "release-keys";
    public static final long TIME = 1725494400000L;
    public static final String TYPE = "user";
    public static final String UNKNOWN = "unknown";
    public static final String USER = "android-build";

    public Build() {
        throw new RuntimeException("This class cannot be instantiated!");
    }

    public static String getRadioVersion() {
        throw new RuntimeException("Stub!");
    }

    public static class VERSION_CODES {
        public static final int BASE = 1;
        public static final int BASE_1_1 = 2;
        public static final int CUPCAKE = 3;
        public static final int CUR_DEVELOPMENT = 10000;
        public static final int DONUT = 4;
        public static final int ECLAIR = 5;
        public static final int ECLAIR_0_1 = 6;
        public static final int ECLAIR_MR1 = 7;
        public static final int FROYO = 8;
        public static final int GINGERBREAD = 9;
        public static final int GINGERBREAD_MR1 = 10;
        public static final int HONEYCOMB = 11;
        public static final int HONEYCOMB_MR1 = 12;
        public static final int HONEYCOMB_MR2 = 13;
        public static final int ICE_CREAM_SANDWICH = 14;
        public static final int ICE_CREAM_SANDWICH_MR1 = 15;
        public static final int JELLY_BEAN = 16;
        public static final int JELLY_BEAN_MR1 = 17;
        public static final int JELLY_BEAN_MR2 = 18;
        public static final int KITKAT = 19;
        public static final int KITKAT_WATCH = 20;
        public static final int LOLLIPOP = 21;
        public static final int LOLLIPOP_MR1 = 22;
        public static final int M = 23;
        public static final int N = 24;
        public static final int O = 25;
    }

    public static class VERSION {
        public static final String BASE_OS = "";
        public static final String CODENAME = "REL";
        public static final String INCREMENTAL = "12231197";
        public static final int PREVIEW_SDK_INT = 0;
        public static final String RELEASE = "14";
        /** @deprecated */
        @Deprecated
        public static final String SDK = null;
        public static final int SDK_INT = 0;
        public static final String SECURITY_PATCH = "2024-09-05";

        public VERSION() {
            throw new RuntimeException("Stub!");
        }
    }
}
