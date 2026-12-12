package com.antigravity.supereco;

import java.util.Arrays;

final class DisplayOptions {
    static final int MIN_SECONDS = 2;
    static final int MAX_SECONDS = 300;
    static final int DEFAULT_SECONDS = 4;

    private DisplayOptions() { }

    static boolean valid(int seconds) {
        return seconds >= MIN_SECONDS && seconds <= MAX_SECONDS;
    }

    static int interval(String stored) {
        try {
            int seconds = Integer.parseInt(stored);
            return valid(seconds) ? seconds : DEFAULT_SECONDS;
        } catch (NumberFormatException ignored) {
            return DEFAULT_SECONDS;
        }
    }

    static int nearest(long[] times, long target) {
        int index = Arrays.binarySearch(times, target);
        if (index >= 0) return index;
        int right = -index - 1;
        if (right == 0) return 0;
        if (right == times.length) return right - 1;
        return target - times[right - 1] <= times[right] - target ? right - 1 : right;
    }
}
