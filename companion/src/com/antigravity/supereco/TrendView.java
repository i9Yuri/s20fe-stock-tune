package com.antigravity.supereco;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.view.MotionEvent;
import android.view.View;

import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.Date;
import java.util.List;
import java.util.Locale;

final class TrendView extends View {
    interface SelectionListener {
        void onSelection(Sample point, int index);
    }

    private final Paint grid = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint signal = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint dot = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint labels = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path trace = new Path();
    private final List<Sample> points;
    private final long[] times;
    private final double min;
    private final double max;
    private final float density;
    private final String[] levels;
    private final String startLabel;
    private final String endLabel;
    private float left;
    private float right;
    private float top;
    private float bottom;
    private int selected;
    private SelectionListener listener;

    TrendView(Context context, List<Sample> samples, int signalColor, int gridColor,
              int labelColor, String unit) {
        super(context);
        points = new ArrayList<>(samples);
        points.sort(Comparator.comparingLong(sample -> sample.at));
        times = new long[points.size()];
        double minimum = points.get(0).value;
        double maximum = minimum;
        for (int i = 0; i < points.size(); i++) {
            Sample point = points.get(i);
            times[i] = point.at;
            minimum = Math.min(minimum, point.value);
            maximum = Math.max(maximum, point.value);
        }
        double padding = maximum - minimum < 0.1 ? 0.5 : 0;
        min = minimum - padding;
        max = maximum + padding;
        selected = points.size() - 1;
        density = getResources().getDisplayMetrics().density;
        grid.setColor(gridColor);
        grid.setStrokeWidth(density);
        signal.setColor(signalColor);
        signal.setStrokeWidth(2 * density);
        signal.setStrokeCap(Paint.Cap.ROUND);
        signal.setStrokeJoin(Paint.Join.ROUND);
        signal.setStyle(Paint.Style.STROKE);
        dot.setColor(signalColor);
        labels.setColor(labelColor);
        labels.setTextSize(11 * density);
        Locale locale = new Locale("pt", "BR");
        levels = new String[] {
            String.format(locale, "%.1f %s", max, unit),
            String.format(locale, "%.1f %s", (max + min) / 2, unit),
            String.format(locale, "%.1f %s", min, unit)
        };
        SimpleDateFormat ticks = new SimpleDateFormat("dd/MM HH:mm", locale);
        startLabel = ticks.format(new Date(times[0]));
        endLabel = ticks.format(new Date(times[times.length - 1]));
        setClickable(true);
        setFocusable(true);
    }

    void setSelectionListener(SelectionListener listener) {
        this.listener = listener;
        select(selected);
    }

    void step(int delta) {
        select(Math.max(0, Math.min(points.size() - 1, selected + delta)));
    }

    private void select(int index) {
        selected = index;
        if (listener != null) listener.onSelection(points.get(index), index);
        invalidate();
    }

    @Override
    protected void onSizeChanged(int width, int height, int oldWidth, int oldHeight) {
        float widest = 0;
        for (String level : levels) widest = Math.max(widest, labels.measureText(level));
        left = Math.min(width * 0.42f, widest + 7 * density);
        right = Math.max(left + 1, width - 5 * density);
        top = 13 * density;
        bottom = Math.max(top + 1, height - 41 * density);
        trace.reset();
        for (int i = 0; i < points.size(); i++) {
            float x = x(i);
            float y = y(i);
            if (i == 0) trace.moveTo(x, y);
            else trace.lineTo(x, y);
        }
    }

    private float x(int index) {
        long duration = times[times.length - 1] - times[0];
        return duration == 0 ? (left + right) / 2
                : left + (right - left) * ((times[index] - times[0]) / (float) duration);
    }

    private float y(int index) {
        return top + (bottom - top) * (float) ((max - points.get(index).value) / (max - min));
    }

    @Override
    protected void onDraw(Canvas canvas) {
        for (int i = 0; i < levels.length; i++) {
            float level = top + (bottom - top) * i / 2;
            canvas.drawLine(left, level, right, level, grid);
            canvas.drawText(levels[i], 0, level + 4 * density, labels);
        }
        canvas.drawPath(trace, signal);
        canvas.drawLine(x(selected), top, x(selected), bottom, grid);
        canvas.drawCircle(x(selected), y(selected), 4 * density, dot);
        canvas.drawText(startLabel, left, bottom + 16 * density, labels);
        float endWidth = labels.measureText(endLabel);
        if (!endLabel.equals(startLabel) && left + labels.measureText(startLabel) + 6 * density < right - endWidth) {
            canvas.drawText(endLabel, right - endWidth, bottom + 16 * density, labels);
        }
        String axis = "Data e horário";
        canvas.drawText(axis, (left + right - labels.measureText(axis)) / 2, bottom + 34 * density, labels);
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                return true;
            case MotionEvent.ACTION_UP:
                float fraction = Math.max(0, Math.min(1, (event.getX() - left) / (right - left)));
                long duration = times[times.length - 1] - times[0];
                select(DisplayOptions.nearest(times, times[0] + Math.round(fraction * (double) duration)));
                performClick();
                return true;
            default:
                return super.onTouchEvent(event);
        }
    }

    @Override
    public boolean performClick() {
        super.performClick();
        return true;
    }

    static final class Sample {
        final long at;
        final double value;

        Sample(long at, double value) {
            this.at = at;
            this.value = value;
        }
    }
}
