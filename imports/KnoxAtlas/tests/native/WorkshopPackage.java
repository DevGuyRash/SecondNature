import zombie.ZomboidFileSystem;
import zombie.core.znet.SteamWorkshopItem;

public final class WorkshopPackage {
    public static void main(String[] args) throws Exception {
        ZomboidFileSystem.instance.setCacheDir(args[1]);
        ZomboidFileSystem.instance.init();
        SteamWorkshopItem item = new SteamWorkshopItem(args[0]);
        if (!item.readWorkshopTxt()) {
            throw new IllegalStateException("Native uploader could not read workshop.txt");
        }
        String failure = item.validateContents();
        if (failure != null) {
            throw new IllegalStateException("Native uploader rejected the package: " + failure);
        }
        System.out.println("PASS native Workshop metadata, preview, version folders, mod IDs, and content types");
    }
}
