package com.antigravity.supereco;

public final class TestLiveChart {
    public static void main(String[] args) {
        check(DisplayOptions.interval("17") == 17);
        check(DisplayOptions.interval(null) == 4);
        check(DisplayOptions.interval("0") == 4);
        check(DisplayOptions.interval("301") == 4);
        long[] times = {1000, 2000, 10000};
        check(DisplayOptions.nearest(times, 0) == 0);
        check(DisplayOptions.nearest(times, 6000) == 1);
        check(DisplayOptions.nearest(times, 6001) == 2);
        check(DisplayOptions.nearest(times, 20000) == 2);
    }

    private static void check(boolean passed) {
        if (!passed) throw new AssertionError();
    }
}
