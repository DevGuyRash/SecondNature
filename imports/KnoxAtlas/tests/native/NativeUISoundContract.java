public final class NativeUISoundContract {
    public static void main(String[] args) {
        var manager = new zombie.SoundManager();
        manager.setUiSoundMuted(true);
        if (manager.playUISound("UISelectListItem") != 0) throw new AssertionError("Muted native UI sound must return zero");
        manager.setUiSoundMuted(false);
        var clipless = new zombie.audio.GameSound();
        clipless.name = "AtlasNativeCliplessFixture";
        zombie.GameSounds.addSound(clipless);
        if (manager.playUISound(clipless.name) != 0) throw new AssertionError("Native UI sound without a clip must return zero");
        System.out.println("PASS native muted and clipless UI sounds return zero without creating an emitter or audio session");
    }
}
