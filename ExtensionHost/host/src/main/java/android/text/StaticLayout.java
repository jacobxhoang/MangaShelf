package android.text;

import android.annotation.NonNull;
import android.annotation.Nullable;
import android.graphics.Canvas;
import android.graphics.Paint;
import java.util.ArrayList;
import java.util.List;

/**
 * Yomu: AndroidCompat's StaticLayout lays text out with java.awt, which iOS's Java runtime does not
 * have. This version wraps text by width and keeps the lines' heights and offsets, and draws each
 * line through Canvas (whose text drawing is a no-op on iOS). It extends Layout, so the layout API
 * extensions call is the same.
 */
public class StaticLayout extends Layout {

    private final int[] starts;
    private final int[] tops;
    private final int[] descents;
    private final int textLength;
    private final int totalHeight;
    private final int lineHeight;

    public static final class Builder {
        private CharSequence mText;
        private int mStart;
        private int mEnd;
        private TextPaint mPaint;
        private int mWidth;
        private Alignment mAlignment = Alignment.ALIGN_NORMAL;
        private TextDirectionHeuristic mTextDir = TextDirectionHeuristics.FIRSTSTRONG_LTR;
        private float mSpacingMult = 1.0f;
        private float mSpacingAdd = 0.0f;
        private boolean mIncludePad = true;
        private boolean mFallbackLineSpacing = false;
        private int mEllipsizedWidth;
        private TextUtils.TruncateAt mEllipsize;
        private int mMaxLines = Integer.MAX_VALUE;
        private int mBreakStrategy = BREAK_STRATEGY_SIMPLE;
        private int mHyphenationFrequency = HYPHENATION_FREQUENCY_NONE;
        @Nullable private int[] mLeftIndents;
        @Nullable private int[] mRightIndents;
        private int mJustificationMode = JUSTIFICATION_MODE_NONE;
        private boolean mUseBoundsForWidth;
        private boolean mShiftDrawingOffsetForStartOverhang;
        @Nullable private Paint.FontMetrics mMinimumFontMetrics;

        private Builder() {}

        public Builder(@NonNull CharSequence text, int start, int end, @NonNull TextPaint paint, int width) {
            mText = text;
            mStart = start;
            mEnd = end;
            mPaint = paint;
            mWidth = width;
            mEllipsizedWidth = width;
        }

        @NonNull
        public static Builder obtain(@NonNull CharSequence source, int start, int end,
                @NonNull TextPaint paint, int width) {
            return new Builder(source, start, end, paint, width);
        }

        public Builder setText(CharSequence source) {
            return setText(source, 0, source.length());
        }

        @NonNull
        public Builder setText(@NonNull CharSequence source, int start, int end) {
            mText = source;
            mStart = start;
            mEnd = end;
            return this;
        }

        @NonNull
        public Builder setPaint(@NonNull TextPaint paint) {
            mPaint = paint;
            return this;
        }

        @NonNull
        public Builder setWidth(int width) {
            mWidth = width;
            if (mEllipsize == null) mEllipsizedWidth = width;
            return this;
        }

        @NonNull
        public Builder setAlignment(@NonNull Alignment alignment) {
            mAlignment = alignment;
            return this;
        }

        @NonNull
        public Builder setTextDirection(@NonNull TextDirectionHeuristic textDir) {
            mTextDir = textDir;
            return this;
        }

        @NonNull
        public Builder setLineSpacing(float spacingAdd, float spacingMult) {
            mSpacingAdd = spacingAdd;
            mSpacingMult = spacingMult;
            return this;
        }

        @NonNull
        public Builder setIncludePad(boolean includePad) {
            mIncludePad = includePad;
            return this;
        }

        @NonNull
        public Builder setUseLineSpacingFromFallbacks(boolean useLineSpacingFromFallbacks) {
            mFallbackLineSpacing = useLineSpacingFromFallbacks;
            return this;
        }

        @NonNull
        public Builder setEllipsizedWidth(int ellipsizedWidth) {
            mEllipsizedWidth = ellipsizedWidth;
            return this;
        }

        @NonNull
        public Builder setEllipsize(@Nullable TextUtils.TruncateAt ellipsize) {
            mEllipsize = ellipsize;
            return this;
        }

        @NonNull
        public Builder setMaxLines(int maxLines) {
            mMaxLines = maxLines;
            return this;
        }

        @NonNull
        public Builder setBreakStrategy(int breakStrategy) {
            mBreakStrategy = breakStrategy;
            return this;
        }

        @NonNull
        public Builder setHyphenationFrequency(int hyphenationFrequency) {
            mHyphenationFrequency = hyphenationFrequency;
            return this;
        }

        @NonNull
        public Builder setIndents(@Nullable int[] leftIndents, @Nullable int[] rightIndents) {
            mLeftIndents = leftIndents;
            mRightIndents = rightIndents;
            return this;
        }

        @NonNull
        public Builder setJustificationMode(int justificationMode) {
            mJustificationMode = justificationMode;
            return this;
        }

        @NonNull
        public Builder setUseBoundsForWidth(boolean useBoundsForWidth) {
            mUseBoundsForWidth = useBoundsForWidth;
            return this;
        }

        @NonNull
        public Builder setShiftDrawingOffsetForStartOverhang(boolean shiftDrawingOffsetForStartOverhang) {
            mShiftDrawingOffsetForStartOverhang = shiftDrawingOffsetForStartOverhang;
            return this;
        }

        public Builder setCalculateBounds(boolean value) {
            return this;
        }

        @NonNull
        public Builder setMinimumFontMetrics(@Nullable Paint.FontMetrics minimumFontMetrics) {
            mMinimumFontMetrics = minimumFontMetrics;
            return this;
        }

        @NonNull
        public Builder setAddLastLineLineSpacing(boolean value) {
            return this;
        }

        @NonNull
        public StaticLayout build() {
            return new StaticLayout(this);
        }
    }

    @Deprecated
    public StaticLayout(CharSequence source, TextPaint paint, int width, Alignment align,
            float spacingmult, float spacingadd, boolean includepad) {
        this(source, 0, source.length(), paint, width, align, spacingmult, spacingadd, includepad);
    }

    @Deprecated
    public StaticLayout(CharSequence source, int bufstart, int bufend, TextPaint paint, int outerwidth,
            Alignment align, float spacingmult, float spacingadd, boolean includepad) {
        this(source, bufstart, bufend, paint, outerwidth, align, spacingmult, spacingadd, includepad,
                null, 0);
    }

    @Deprecated
    public StaticLayout(CharSequence source, int bufstart, int bufend, TextPaint paint, int outerwidth,
            Alignment align, float spacingmult, float spacingadd, boolean includepad,
            TextUtils.TruncateAt ellipsize, int ellipsizedWidth) {
        this(new Builder(source, bufstart, bufend, paint, outerwidth)
                .setAlignment(align)
                .setLineSpacing(spacingadd, spacingmult)
                .setIncludePad(includepad)
                .setEllipsize(ellipsize)
                .setEllipsizedWidth(ellipsizedWidth));
    }

    @Deprecated
    public StaticLayout(CharSequence source, int bufstart, int bufend, TextPaint paint, int outerwidth,
            Alignment align, TextDirectionHeuristic textDir, float spacingmult, float spacingadd,
            boolean includepad, TextUtils.TruncateAt ellipsize, int ellipsizedWidth, int maxLines) {
        this(new Builder(source, bufstart, bufend, paint, outerwidth)
                .setAlignment(align)
                .setTextDirection(textDir)
                .setLineSpacing(spacingadd, spacingmult)
                .setIncludePad(includepad)
                .setEllipsize(ellipsize)
                .setEllipsizedWidth(ellipsizedWidth)
                .setMaxLines(maxLines));
    }

    private StaticLayout(Builder b) {
        super(b.mText, b.mPaint, b.mWidth, b.mAlignment, b.mTextDir, b.mSpacingMult, b.mSpacingAdd,
                b.mIncludePad, b.mFallbackLineSpacing, b.mEllipsizedWidth, b.mEllipsize, b.mMaxLines,
                b.mBreakStrategy, b.mHyphenationFrequency, b.mLeftIndents, b.mRightIndents,
                b.mJustificationMode, b.mUseBoundsForWidth, b.mShiftDrawingOffsetForStartOverhang,
                b.mMinimumFontMetrics);

        CharSequence source = b.mText;
        int start = Math.max(0, Math.min(b.mStart, source.length()));
        int end = Math.max(start, Math.min(b.mEnd, source.length()));
        String text = source.subSequence(start, end).toString();
        textLength = source.length();

        float textSize = b.mPaint.getTextSize();
        if (!(textSize > 0f)) textSize = 12f;
        int width = Math.max(1, b.mWidth);
        int maxChars = Math.max(1, (int) (width / Math.max(1f, textSize * 0.55f * b.mPaint.getTextScaleX())));
        int line = Math.max(1, (int) Math.ceil(textSize * 1.2f * b.mSpacingMult + b.mSpacingAdd));
        int descent = Math.max(1, (int) Math.ceil(textSize * 0.25f));
        lineHeight = line;

        List<int[]> bounds = new ArrayList<>();
        int n = text.length();
        if (n == 0) {
            bounds.add(new int[] {start, start});
        } else {
            int i = 0;
            while (i < n) {
                int lineStart = i;
                int limit = Math.min(n, i + maxChars);
                int nl = text.indexOf('\n', i);
                if (nl >= 0 && nl < limit) {
                    bounds.add(new int[] {start + lineStart, start + nl});
                    i = nl + 1;
                    continue;
                }
                int lineEnd = limit;
                if (limit < n) {
                    int br = -1;
                    for (int k = limit; k > i; k--) {
                        char c = text.charAt(k - 1);
                        if (c == ' ' || c == '\t' || c == '-') {
                            br = k;
                            break;
                        }
                    }
                    if (br > i) lineEnd = br;
                }
                bounds.add(new int[] {start + lineStart, start + lineEnd});
                i = lineEnd;
                if (i == lineStart) i++;
            }
        }

        int count = bounds.size();
        starts = new int[count];
        tops = new int[count];
        descents = new int[count];
        int y = 0;
        for (int i = 0; i < count; i++) {
            starts[i] = bounds.get(i)[0] > 0 ? bounds.get(i)[0] : 0;
            tops[i] = y;
            descents[i] = descent;
            y += line;
        }
        totalHeight = y;
    }

    @Override
    public int getLineCount() {
        return starts.length;
    }

    @Override
    public int getLineTop(int line) {
        if (line >= starts.length) return totalHeight;
        return tops[Math.max(0, line)];
    }

    @Override
    public int getLineDescent(int line) {
        if (line >= descents.length) return 0;
        return descents[Math.max(0, line)];
    }

    @Override
    public int getLineStart(int line) {
        if (line >= starts.length) return textLength;
        return starts[Math.max(0, line)];
    }

    @Override
    public int getParagraphDirection(int line) {
        return DIR_LEFT_TO_RIGHT;
    }

    @Override
    public boolean getLineContainsTab(int line) {
        return false;
    }

    @Override
    public Directions getLineDirections(int line) {
        return DIRS_ALL_LEFT_TO_RIGHT;
    }

    @Override
    public int getTopPadding() {
        return 0;
    }

    @Override
    public int getBottomPadding() {
        return 0;
    }

    @Override
    public int getEllipsisStart(int line) {
        return 0;
    }

    @Override
    public int getEllipsisCount(int line) {
        return 0;
    }
}
