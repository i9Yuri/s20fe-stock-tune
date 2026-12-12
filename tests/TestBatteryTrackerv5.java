package com.antigravity.supereco;

public final class TestBatteryTrackerv5 {
    public static void main(String[] args) {
        close(4200, BatteryTracker.estimateCapacityMah(20, 60, 1000000, 2680000,
                1680000, 3600000, 245, 345, true));
        missing(BatteryTracker.estimateCapacityMah(20, 30, 1000000, 1420000,
                420000, 3600000, 245, 345, true));
        missing(BatteryTracker.estimateCapacityMah(20, 60, 1000000, 2680000,
                450000, 3600000, 245, 345, true));
        missing(BatteryTracker.estimateCapacityMah(20, 60, 1000000, 2680000,
                1680000, 3600000, 245, 465, true));
        close(120, BatteryTracker.estimateResistanceMohm(-100000, 4000000,
                -600000, 3940000, 20_000, 2, 0, false));
        missing(BatteryTracker.estimateResistanceMohm(-100000, 4000000,
                -600000, 3940000, 200_000, 2, 0, false));
        missing(BatteryTracker.estimateResistanceMohm(-100000, 4000000,
                -600000, 3940000, 20_000, 2, 0, true));
    }
    private static void close(double expected, double actual) {
        if (!Double.isFinite(actual) || Math.abs(expected - actual) > .01) {
            throw new AssertionError("expected " + expected + ", got " + actual);
        }
    }
    private static void missing(double actual) {
        if (Double.isFinite(actual)) throw new AssertionError("expected unavailable, got " + actual);
    }
}
