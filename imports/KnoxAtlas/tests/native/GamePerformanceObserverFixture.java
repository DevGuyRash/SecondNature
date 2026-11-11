import java.lang.management.ManagementFactory;

public final class GamePerformanceObserverFixture {
    public static int mode;
    public static volatile Object consumed;

    public static void frameStep() throws InterruptedException {
        switch (mode) {
            case 1 -> Thread.sleep(60);
            case 2 -> {
                var clock = ManagementFactory.getThreadMXBean();
                long until = clock.getCurrentThreadCpuTime() + 20_000_000;
                long value = 1;
                while (clock.getCurrentThreadCpuTime() < until) {
                    for (int n = 0; n < 1000; n++) value = Long.rotateLeft(value + n, 7);
                }
                consumed = value;
            }
            case 3 -> throw new IllegalStateException("Expected diagnostic failure");
            case 4 -> {
                try { throw new IllegalArgumentException("Caught diagnostic failure"); }
                catch (IllegalArgumentException expected) { consumed = expected; }
            }
            case 5 -> { consumed = new byte[1_048_576]; System.gc(); }
            default -> { return; }
        }
    }
}
