import java.lang.reflect.Method;
import zombie.radio.ZomboidRadio;
import zombie.radio.devices.DeviceData;
import zombie.worldMap.WorldMapRenderer;

public final class NativeDistanceContract {
    public static void main(String[] args) throws Exception {
        zombie.core.random.RandStandard.INSTANCE.init();
        Method distance = ZomboidRadio.class.getDeclaredMethod("GetDistance", int.class, int.class, int.class, int.class);
        distance.setAccessible(true);
        var radio = ZomboidRadio.getInstance();
        for (int[] row : new int[][]{{0, 0, 3, 4, 5}, {100, 200, 400, 600, 500}, {-10, 5, -10, 6, 1}, {5, 5, 5, 5, 0}}) {
            int actual = (Integer) distance.invoke(radio, row[0], row[1], row[2], row[3]);
            if (actual != row[4]) throw new AssertionError("Native radio horizontal distance " + actual);
            var data = new DeviceData();
            var on = DeviceData.class.getDeclaredField("isTurnedOn");
            on.setAccessible(true);
            on.setBoolean(data, true);
            var volume = DeviceData.class.getDeclaredField("deviceVolume");
            volume.setAccessible(true);
            volume.setFloat(data, 0);
            data.doReceiveSignal(actual);
            if (data.getLastRecordedDistance() != actual) throw new AssertionError("Native radio changed the distance");
            System.out.println("NATIVE_HORIZONTAL_DISTANCE=" + actual);
        }
        var renderer = new WorldMapRenderer();
        renderer.setMap(new zombie.worldMap.WorldMap(), 0, 0, 800, 600);
        double metersPerPixel = 40075016.68557849 / (600 * Math.pow(2, 18));
        if (Math.abs(renderer.getWorldScale(18) - 1 / metersPerPixel) > 0.00001) {
            throw new AssertionError("Native map scale differs from the meter projection");
        }
        System.out.println("PASS native horizontal unit and unchanged radio signal distance");
    }
}
