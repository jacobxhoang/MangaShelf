/*
 * Copyright (C) 2006 The Android Open Source Project
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

package android.graphics;

import android.annotation.NonNull;
import android.annotation.Nullable;
import android.annotation.TestApi;
import android.content.res.AssetManager;
import android.util.Log;
import com.android.internal.util.Preconditions;
import java.awt.Font;
import java.awt.FontFormatException;
import java.awt.font.TextAttribute;
import java.io.File;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.text.AttributedString;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.List;
import java.util.stream.Stream;
import java.util.stream.Collectors;
import android.annotation.NonNull;


public class Typeface {

    private static String TAG = "Typeface";

    /** @hide */
    public static final boolean ENABLE_LAZY_TYPEFACE_INITIALIZATION = true;

    /** The default NORMAL typeface object */
    public static final Typeface DEFAULT;
    public static final Typeface DEFAULT_BOLD;
    /** The NORMAL style of the default sans serif typeface. */
    public static final Typeface SANS_SERIF;
    /** The NORMAL style of the default serif typeface. */
    public static final Typeface SERIF;
    /** The NORMAL style of the default monospace typeface. */
    public static final Typeface MONOSPACE;

    public @interface Style {}

    // Style
    public static final int NORMAL = 0;
    public static final int BOLD = 1;
    public static final int ITALIC = 2;
    public static final int BOLD_ITALIC = 3;
    /** @hide */ public static final int STYLE_MASK = 0x03;

    public static final String DEFAULT_FAMILY = "sans-serif";

    private final Font mFont;
    private final List<Font> mFallbackFonts;
    private final int mStyle;

    /** Returns the typeface's weight value */
    public int getWeight() {
        if (mFont == null) return Builder.NORMAL_WEIGHT;
        try {
            Map<TextAttribute, Object> atts = (Map<TextAttribute, Object>) mFont.getAttributes();
            Object weight = atts.getOrDefault(TextAttribute.WEIGHT, TextAttribute.WEIGHT_REGULAR);
            if (weight instanceof Float) {
                float w = ((Float) weight).floatValue();
                // undo the transformation
                return (int) ((w - TextAttribute.WEIGHT_REGULAR) / (TextAttribute.WEIGHT_BOLD - TextAttribute.WEIGHT_REGULAR) * (Builder.BOLD_WEIGHT - Builder.NORMAL_WEIGHT) + Builder.NORMAL_WEIGHT);
            }
        } catch (LinkageError | RuntimeException e) {
            // No java.awt fonts on this runtime.
        }
        return Builder.NORMAL_WEIGHT;
    }

    public float getJavaWeight() {
        if (mFont == null) return 1.0f;
        try {
            Map<TextAttribute, Object> atts = (Map<TextAttribute, Object>) mFont.getAttributes();
            Object weight = atts.getOrDefault(TextAttribute.WEIGHT, TextAttribute.WEIGHT_REGULAR);
            if (weight instanceof Float) {
                return ((Float) weight).floatValue();
            }
        } catch (LinkageError | RuntimeException e) {
            // No java.awt fonts on this runtime.
        }
        return 1.0f;
    }

    /** Returns the typeface's intrinsic style attributes */
    public @Style int getStyle() {
        return mStyle;
    }

    /** Returns true if getStyle() has the BOLD bit set. */
    public final boolean isBold() {
        return (mStyle & BOLD) != 0;
    }

    /** Returns true if getStyle() has the ITALIC bit set. */
    public final boolean isItalic() {
        return (mStyle & ITALIC) != 0;
    }

    public final @Nullable String getSystemFontFamilyName() {
        if (mFont == null) return null;
        try {
            return mFont.getFamily();
        } catch (LinkageError | RuntimeException e) {
            return null;
        }
    }

    public static Typeface findFromCache(AssetManager mgr, String path) {
        throw new RuntimeException("Stub!");
    }

    public static final class Builder {
        /** @hide */
        public static final int NORMAL_WEIGHT = 400;
        /** @hide */
        public static final int BOLD_WEIGHT = 700;

        private final String mPath;

        private Font mFont;
        private int mStyle;
        private Map<TextAttribute, Object> mAttributes;

        private String mFallbackFamilyName;

        public Builder(@NonNull File path) {
            mFont = loadFont(path);
            Log.v(TAG, "Font loaded from " + path.toURI());
            mPath = null;
            mStyle = 0;
            mAttributes = new HashMap<TextAttribute, Object>();
        }

        public Builder(@NonNull FileDescriptor fd) {
            throw new RuntimeException("Stub!");
        }

        public Builder(@NonNull String path) {
            mFont = loadFont(new File(path));
            mPath = path;
            mStyle = 0;
            mAttributes = new HashMap<TextAttribute, Object>();
        }

        public Builder(@NonNull AssetManager assetManager, @NonNull String path) {
            throw new RuntimeException("Stub!");
        }

        public Builder(@NonNull AssetManager assetManager, @NonNull String path, boolean isAsset,
                int cookie) {
            throw new RuntimeException("Stub!");
        }

        public Builder setWeight(int weight) {
            // java font weight does not follow typical weight distribution
            // In Java, regular weight is at 1.0 and bold at 2.0, compared to 400 and 700 in TTF
            // Typical range is 0 to 1000

            float jWeight = (weight - NORMAL_WEIGHT) / (BOLD_WEIGHT - NORMAL_WEIGHT) * (TextAttribute.WEIGHT_BOLD - TextAttribute.WEIGHT_REGULAR) + TextAttribute.WEIGHT_REGULAR;
            mAttributes.put(TextAttribute.WEIGHT, jWeight);
            return this;
        }

        public Builder setItalic(boolean italic) {
            if (italic) {
                mStyle |= Font.ITALIC;
            } else {
                mStyle &= ~Font.ITALIC;
            }
            return this;
        }

        public Builder setTtcIndex(int ttcIndex) {
            throw new RuntimeException("Stub!");
        }

        public Builder setFontVariationSettings(@Nullable String variationSettings) {
            throw new RuntimeException("Stub!");
        }

        public Builder setFallback(@Nullable String familyName) {
            mFallbackFamilyName = familyName;
            return this;
        }

        private Typeface resolveFallbackTypeface() {
            if (mFallbackFamilyName == null) {
                return null;
            }

            return new Typeface(new Font(mFallbackFamilyName, mStyle, 12).deriveFont(mAttributes));
        }

        public Typeface build() {
            if (mFont == null) return resolveFallbackTypeface();
            return new Typeface(mFont.deriveFont(mStyle).deriveFont(mAttributes));
        }

        private Font loadFont(File fontFile) {
            try {
                return Font.createFont(Font.TRUETYPE_FONT, fontFile);
            } catch (FontFormatException ex) {
                Log.v(TAG, "Failed to create font as TTF", ex);
            } catch (IOException ex) {
                Log.v(TAG, "Failed to create font as TTF", ex);
                throw new RuntimeException(ex);
            }
            try {
                return Font.createFont(Font.TYPE1_FONT, fontFile);
            } catch (FontFormatException ex) {
                Log.v(TAG, "Failed to create font as T1", ex);
            } catch (IOException ex) {
                Log.v(TAG, "Failed to create font as T1", ex);
                throw new RuntimeException(ex);
            }
            return null;
        }
    }

    public static Typeface create(String familyName, @Style int style) {
        Typeface base = null;
        try {
            base = getSystemDefaultTypeface(familyName);
        } catch (LinkageError | RuntimeException e) {
            // iOS's Java runtime has no java.awt fonts: keep the style on its own.
        }
        return create(base, style);
    }

    public static Typeface create(Typeface family, @Style int style) {
        if ((style & ~STYLE_MASK) != 0) {
            style = NORMAL;
        }
        if (family == null) {
            try {
                family = getSystemDefaultTypeface(DEFAULT_FAMILY);
            } catch (LinkageError | RuntimeException e) {
                family = null;
            }
        }
        if (family == null || family.mFont == null) {
            return new Typeface(null, Collections.<Font>emptyList(), style);
        }
        try {
            if (family.getStyle() == style) return family;
            List<Font> fallbacks = new ArrayList<Font>();
            for (Font font : family.mFallbackFonts) {
                fallbacks.add(font.deriveFont(style));
            }
            return new Typeface(family.mFont.deriveFont(style), fallbacks);
        } catch (LinkageError | RuntimeException e) {
            return new Typeface(null, Collections.<Font>emptyList(), style);
        }
    }

    public static @NonNull Typeface create(@Nullable Typeface family,
            int weight, boolean italic) {
        Preconditions.checkArgumentInRange(weight, 0, 1000, "weight");
        if (family == null) {
            try {
                family = getSystemDefaultTypeface(DEFAULT_FAMILY);
            } catch (LinkageError | RuntimeException e) {
                family = null;
            }
        }
        int style = (weight >= Builder.BOLD_WEIGHT ? BOLD : NORMAL) | (italic ? ITALIC : 0);
        if (family == null || family.mFont == null) {
            return new Typeface(null, Collections.<Font>emptyList(), style);
        }
        try {
            return createWeightStyle(family, weight, italic);
        } catch (LinkageError | RuntimeException e) {
            return new Typeface(null, Collections.<Font>emptyList(), style);
        }
    }

    private static @NonNull Typeface createWeightStyle(@NonNull Typeface base,
            int weight, boolean italic) {
        int style = (weight >= Builder.BOLD_WEIGHT ? BOLD : NORMAL) | (italic ? ITALIC : 0);
        if (base.mFont == null) {
            return new Typeface(null, Collections.<Font>emptyList(), style);
        }
        return new Typeface(base.mFont.deriveFont(style), base.mFallbackFonts);
    }

    public static Typeface defaultFromStyle(@Style int style) {
        return create((Typeface) null, style);
    }

    public static Typeface createFromAsset(AssetManager mgr, String path) {
        Preconditions.checkNotNull(path); // for backward compatibility
        Preconditions.checkNotNull(mgr);

        Typeface typeface = new Builder(mgr, path).build();
        if (typeface != null) return typeface;
        // check if the file exists, and throw an exception for backward compatibility
        try (InputStream inputStream = mgr.open(path)) {
        } catch (IOException e) {
            throw new RuntimeException("Font asset not found " + path);
        }

        return Typeface.DEFAULT;
    }

    public Typeface(Font fnt) {
        this(fnt, Collections.<Font>emptyList());
    }

    public Typeface(Font fnt, List<Font> fallbackFonts) {
        mFont = fnt;
        mFallbackFonts = fallbackFonts;
        mStyle = styleOf(fnt);
    }

    private Typeface(Font fnt, List<Font> fallbackFonts, int style) {
        mFont = fnt;
        mFallbackFonts = fallbackFonts;
        mStyle = style & STYLE_MASK;
    }

    private static int styleOf(Font fnt) {
        if (fnt == null) return NORMAL;
        try {
            return fnt.getStyle() & STYLE_MASK;
        } catch (LinkageError | RuntimeException e) {
            return NORMAL;
        }
    }

    public Map<TextAttribute, Object> getAttributes() {
        if (mFont == null) return Collections.emptyMap();
        try {
            return (Map<TextAttribute, Object>) mFont.getAttributes();
        } catch (LinkageError | RuntimeException e) {
            return Collections.emptyMap();
        }
    }

    public Typeface deriveFont(Map<TextAttribute, Object> attributes) {
        if (mFont == null) return this;
        try {
            Font mainFont = mFont.deriveFont(attributes);
            List<Font> fallbacks = mFallbackFonts.stream().map(font -> font.deriveFont(attributes))
                .collect(Collectors.toList());
            return new Typeface(mainFont, fallbacks);
        } catch (LinkageError | RuntimeException e) {
            return this;
        }
    }

    public Typeface deriveFont(float size) {
        if (mFont == null) return this;
        try {
            Font mainFont = mFont.deriveFont(size);
            List<Font> fallbacks = mFallbackFonts.stream().map(font -> font.deriveFont(size))
                .collect(Collectors.toList());
            return new Typeface(mainFont, fallbacks);
        } catch (LinkageError | RuntimeException e) {
            return this;
        }
    }

    public Typeface deriveFont(int style, float size) {
        if (mFont == null) {
            return new Typeface(null, Collections.<Font>emptyList(), style);
        }
        try {
            Font mainFont = mFont.deriveFont(style, size);
            List<Font> fallbacks = mFallbackFonts.stream().map(font -> font.deriveFont(style, size))
                .collect(Collectors.toList());
            return new Typeface(mainFont, fallbacks);
        } catch (LinkageError | RuntimeException e) {
            return new Typeface(null, Collections.<Font>emptyList(), style);
        }
    }

    public AttributedString createWithFallback(String text) {
        AttributedString result = new AttributedString(text);
        if (mFont == null) return result;

        int textLength = text.length();
        result.addAttribute(TextAttribute.FONT, mFont, 0, textLength);

        int i = 0;
        while (true) {
            int until = mFont.canDisplayUpTo(result.getIterator(), i, textLength);
            if (until == -1) break;

            boolean found = false;
            // find a fallback font from `until`
            for (int j = 0; j < mFallbackFonts.size(); ++j) {
                int fallbackUntil = until;
                for (; fallbackUntil < textLength; ++fallbackUntil) {
                    if (mFont.canDisplay(text.charAt(fallbackUntil)) || !mFallbackFonts.get(j).canDisplay(text.charAt(fallbackUntil)))
                        break;
                }
                if (fallbackUntil > until) {
                    // use this and advance
                    int end = fallbackUntil >= 0 ? fallbackUntil : textLength;
                    result.addAttribute(TextAttribute.FONT, mFallbackFonts.get(j), until, end);
                    Log.v(TAG, String.format("Fallback: from %d to %d using %s", until, end, mFallbackFonts.get(j).getName()));
                    i = end;
                    found = true;
                    break;
                }
            }

            if (found) continue;

            Log.w(TAG, String.format("No fallback font found at %d, skipping", until));
            i = until + 1;
        }

        return result;
    }

    public static Typeface createFromFile(@Nullable File file) {
        // For the compatibility reasons, leaving possible NPE here.
        // See android.graphics.cts.TypefaceTest#testCreateFromFileByFileReferenceNull

        Typeface typeface = new Builder(file).build();
        if (typeface != null) return typeface;

        // check if the file exists, and throw an exception for backward compatibility
        if (!file.exists()) {
            throw new RuntimeException("Font asset not found " + file.getAbsolutePath());
        }

        return Typeface.DEFAULT;
    }

    public static Typeface createFromFile(@Nullable String path) {
        Preconditions.checkNotNull(path); // for backward compatibility
        return createFromFile(new File(path));
    }

    private static Typeface getSystemDefaultTypeface(@NonNull String familyName) {
        return new Typeface(new Font(familyName, 0, 12));
    }

    public Font getFont() {
        return mFont;
    }

    @Override
    public boolean equals(Object o) {
        if (this == o) return true;
        if (o == null || getClass() != o.getClass()) return false;

        Typeface typeface = (Typeface) o;

        if (mStyle != typeface.mStyle) return false;
        return mFont == null ? typeface.mFont == null : mFont.equals(typeface.mFont);
    }

    @Override
    public int hashCode() {
        return mFont == null ? mStyle : mFont.hashCode();
    }

    private static Font loadFontAsset(String font) {
        try (InputStream defaultNormalStream = ClassLoader.getSystemClassLoader().getResourceAsStream("font/" + font)) {
            return Font.createFont(Font.TRUETYPE_FONT, defaultNormalStream).deriveFont(12.0f);
        } catch (Exception ex) {
            Log.e(TAG, "Failed to load " + font, ex);
            return null;
        }
    }

    private static Typeface withFallback(Font baseFallback, String mainFont, String... fonts) {
        Font main = loadFontAsset(mainFont);
        if (main == null) main = new Font(null, 0, 12);
        List<Font> fallbacks = Stream.concat(Arrays.stream(fonts).map(Typeface::loadFontAsset).filter(f -> f != null), Stream.of(baseFallback))
            .collect(Collectors.toList());
        Log.v(TAG, String.format("Loaded font %s with %d fallback fonts", main.getName(), fallbacks.size()));
        return new Typeface(main, fallbacks);
    }

    // Yomu: iOS's Java runtime has no java.awt fonts, so loading them fails there. The
    // typefaces are then null, which lets Paint (whose constructor reads DEFAULT) work without text.
    static {
        Typeface regular = null;
        Typeface bold = null;
        Typeface serif = null;
        Typeface mono = null;
        try {
            regular = withFallback(new Font(null, 0, 12), "NotoSans/NotoSans-VariableFont_wdth,wght.ttf",  "NotoSans/NotoSansSymbols2-Regular.ttf", "NotoSans/NotoEmoji-VariableFont_wght.ttf");
            bold = regular.deriveFont(Font.BOLD, regular.getFont().getSize2D());
            serif = withFallback(new Font(Font.SERIF, 0, 12), "NotoSans/NotoSerif-VariableFont_wdth,wght.ttf",  "NotoSans/NotoSansSymbols2-Regular.ttf", "NotoSans/NotoEmoji-VariableFont_wght.ttf");
            mono = withFallback(new Font(Font.MONOSPACED, 0, 12), "NotoSans/NotoSansMono-VariableFont_wdth,wght.ttf",  "NotoSans/NotoSansSymbols2-Regular.ttf", "NotoSans/NotoEmoji-VariableFont_wght.ttf");
        } catch (LinkageError | RuntimeException e) {
            // No fonts on this runtime.
        }
        DEFAULT = regular;
        DEFAULT_BOLD = bold;
        SANS_SERIF = regular;
        SERIF = serif;
        MONOSPACE = mono;
    }
}
