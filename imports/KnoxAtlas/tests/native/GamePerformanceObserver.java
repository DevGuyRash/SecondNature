import com.sun.management.ThreadMXBean;
import java.io.BufferedWriter;
import java.io.ByteArrayInputStream;
import java.lang.classfile.ClassFile;
import java.lang.classfile.ClassTransform;
import java.lang.classfile.CodeBuilder;
import java.lang.classfile.CodeElement;
import java.lang.classfile.CodeTransform;
import java.lang.classfile.Label;
import java.lang.classfile.instruction.ReturnInstruction;
import java.lang.constant.ClassDesc;
import java.lang.constant.ConstantDescs;
import java.lang.constant.MethodTypeDesc;
import java.lang.instrument.ClassFileTransformer;
import java.lang.instrument.Instrumentation;
import java.lang.management.ManagementFactory;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.security.MessageDigest;
import java.security.ProtectionDomain;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.Properties;
import java.util.jar.JarFile;

public final class GamePerformanceObserver {
    private static final String JAR_SHA = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287";
    private static final ClassDesc SELF = ClassDesc.of("GamePerformanceObserver");
    private static final MethodTypeDesc VOID = MethodTypeDesc.of(ConstantDescs.CD_void);
    private static final MethodTypeDesc END = MethodTypeDesc.of(ConstantDescs.CD_void, ConstantDescs.CD_boolean);
    private static final ThreadMXBean CLOCK = (ThreadMXBean) ManagementFactory.getThreadMXBean();
    private static long[][] samples;
    private static int size;
    private static long origin, originEpochMillis, deadline, previous, cpu, allocated, wall;
    private static Thread owner;
    private static boolean recording, inFrame, transformed;
    private static int observerFailures;
    private static String reason = "not-started", originalSha = "", transformedSha = "";
    private static String runId = "diagnostic", configurationSha = "", agentSha = "", subject = "diagnostic";
    private static String runBindingSha = "";
    private static Path output;

    private GamePerformanceObserver() {}

    private static String sha(byte[] bytes) throws Exception {
        return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
    }

    private static void configure(int capacity, int seconds) {
        if (capacity < 1 || capacity > 180_000 || seconds < 1 || seconds > 3600) {
            throw new IllegalArgumentException("Observer bounds exceed 180000 frames or 3600 seconds");
        }
        if (!CLOCK.isCurrentThreadCpuTimeSupported() || !CLOCK.isThreadCpuTimeEnabled()
                || !CLOCK.isThreadAllocatedMemorySupported() || !CLOCK.isThreadAllocatedMemoryEnabled()) {
            throw new IllegalStateException("CPU and allocation accounting must already be enabled");
        }
        samples = new long[6][capacity];
        size = 0;
        owner = null;
        previous = 0;
        inFrame = false;
        observerFailures = 0;
        originEpochMillis = System.currentTimeMillis();
        origin = System.nanoTime();
        deadline = origin + seconds * 1_000_000_000L;
        recording = true;
        reason = "recording";
    }

    public static synchronized void begin() {
        if (!recording) return;
        if (owner == null) owner = Thread.currentThread();
        if (Thread.currentThread() != owner || owner.isVirtual() || inFrame) {
            observerFailures++;
            recording = false;
            reason = "thread-or-reentry-failure";
            return;
        }
        wall = System.nanoTime();
        if (wall >= deadline) {
            recording = false;
            reason = "deadline";
            return;
        }
        cpu = CLOCK.getCurrentThreadCpuTime();
        allocated = CLOCK.getCurrentThreadAllocatedBytes();
        inFrame = true;
    }

    public static synchronized void end(boolean failed) {
        if (!inFrame) return;
        if (Thread.currentThread() != owner) {
            observerFailures++;
            recording = false;
            reason = "exit-thread-failure";
            return;
        }
        long endAllocated = CLOCK.getCurrentThreadAllocatedBytes();
        long endCpu = CLOCK.getCurrentThreadCpuTime();
        long endWall = System.nanoTime();
        samples[0][size] = wall - origin;
        samples[1][size] = previous == 0 ? -1 : wall - previous;
        samples[2][size] = endWall - wall;
        samples[3][size] = endCpu - cpu;
        samples[4][size] = endAllocated - allocated;
        samples[5][size] = failed ? 1 : 0;
        previous = wall;
        size++;
        inFrame = false;
        if (size == samples[0].length) {
            recording = false;
            reason = "capacity";
        }
    }

    static byte[] instrument(byte[] bytes) {
        ClassFile files = ClassFile.of();
        var model = files.parse(bytes);
        long targets = model.methods().stream().filter(method -> method.methodName().equalsString("frameStep")
                && method.methodType().equalsString("()V") && method.flags().has(java.lang.reflect.AccessFlag.STATIC)).count();
        if (targets != 1) throw new IllegalArgumentException("Expected one static frameStep()V method");
        byte[] changed = files.transformClass(model, ClassTransform.transformingMethodBodies(
                method -> method.methodName().equalsString("frameStep") && method.methodType().equalsString("()V"),
                CodeTransform.ofStateful(() -> new CodeTransform() {
                    private Label start;
                    @Override public void atStart(CodeBuilder builder) {
                        builder.invokestatic(SELF, "begin", VOID);
                        start = builder.newBoundLabel();
                    }
                    @Override public void accept(CodeBuilder builder, CodeElement element) {
                        if (element instanceof ReturnInstruction) {
                            builder.iconst_0().invokestatic(SELF, "end", END);
                        }
                        builder.with(element);
                    }
                    @Override public void atEnd(CodeBuilder builder) {
                        Label finish = builder.newBoundLabel();
                        Label handler = builder.newBoundLabel();
                        builder.iconst_1().invokestatic(SELF, "end", END).athrow();
                        builder.exceptionCatchAll(start, finish, handler);
                    }
                })));
        var failures = files.verify(changed);
        if (!failures.isEmpty()) throw new IllegalStateException("Transformed class verification failed " + failures);
        return changed;
    }

    public static void premain(String argument, Instrumentation instrumentation) throws Exception {
        Path config = Path.of(argument).toRealPath();
        byte[] configBytes = Files.readAllBytes(config);
        Properties properties = new Properties();
        try (var input = new ByteArrayInputStream(configBytes)) { properties.load(input); }
        runId = properties.getProperty("runId", "");
        subject = properties.getProperty("subject", "");
        configurationSha = sha(configBytes);
        agentSha = properties.getProperty("agentSha256", "");
        runBindingSha = properties.getProperty("runBindingSha256", "");
        if (!runId.matches("[0-9a-f]{32}") || !runBindingSha.matches("[0-9a-f]{64}")
                || !(subject.equals("baseline") || subject.equals("atlas"))) {
            throw new IllegalArgumentException("Observer requires a unique prepared run and declared subject");
        }
        Path runtime = Path.of(properties.getProperty("runtime")).toRealPath();
        Path cache = Path.of(properties.getProperty("cache")).toRealPath();
        output = Path.of(properties.getProperty("output")).toRealPath();
        Path stateRoot = Path.of(System.getProperty("user.home"), ".local/state/app-verification/KnoxAtlas").toRealPath();
        Path agent = Path.of(GamePerformanceObserver.class.getProtectionDomain().getCodeSource().getLocation().toURI()).toRealPath();
        String[] args = ProcessHandle.current().info().arguments().orElseThrow();
        Path executable = Path.of(ProcessHandle.current().info().command().orElseThrow()).toRealPath();
        if (!cache.startsWith(stateRoot) || !output.startsWith(stateRoot) || cache.equals(stateRoot)
                || !config.startsWith(stateRoot) || !Files.isDirectory(cache)
                || !agent.startsWith(stateRoot) || !Files.isRegularFile(agent)
                || !sha(Files.readAllBytes(agent)).equals(agentSha)
                || Arrays.stream(args).filter(value -> value.startsWith("-javaagent:")).count() != 1
                || !Arrays.asList(args).contains("-javaagent:" + agent + "=" + config)
                || !runtime.equals(Path.of("").toRealPath())
                || !executable.equals(runtime.resolve("jre64/bin/java").toRealPath())
                || Arrays.stream(args).filter(value -> value.startsWith("-cachedir=")).count() != 1
                || !Arrays.asList(args).contains("-cachedir=" + cache)
                || !Arrays.asList(args).contains("zombie.gameStates.MainScreenState")
                || !System.getProperty("sun.java.command", "").startsWith("zombie.gameStates.MainScreenState ")
                || Files.exists(output.resolve("frames.csv")) || Files.exists(output.resolve("summary.json"))) {
            throw new IllegalArgumentException("Observer refuses an unowned client, runtime, cache, or reused output");
        }
        Path jar = runtime.resolve("projectzomboid.jar").toRealPath();
        if (!sha(Files.readAllBytes(jar)).equals(JAR_SHA)) throw new IllegalArgumentException("Unreviewed game JAR");
        byte[] expected;
        try (JarFile archive = new JarFile(jar.toFile())) {
            try (var entry = archive.getInputStream(archive.getJarEntry("zombie/GameWindow.class"))) {
                expected = entry.readAllBytes();
            }
        }
        originalSha = sha(expected);
        configure(Integer.parseInt(properties.getProperty("frames")), Integer.parseInt(properties.getProperty("seconds")));
        instrumentation.addTransformer(new ClassFileTransformer() {
            @Override public byte[] transform(ClassLoader loader, String name, Class<?> type,
                    ProtectionDomain domain, byte[] bytes) {
                if (!name.equals("zombie/GameWindow")) return null;
                try {
                    if (type != null || loader == null || domain == null || domain.getCodeSource() == null
                            || !Path.of(domain.getCodeSource().getLocation().toURI()).toRealPath().equals(jar)
                            || !sha(bytes).equals(originalSha) || transformed) {
                        throw new IllegalStateException("GameWindow identity or transform count changed");
                    }
                    byte[] changed = instrument(bytes);
                    transformedSha = sha(changed);
                    transformed = true;
                    return changed;
                } catch (Exception failure) {
                    observerFailures++;
                    recording = false;
                    reason = "transform-failure";
                    System.err.println("KnoxAtlas QA observer rejected GameWindow " + failure);
                    return new byte[0];
                }
            }
        }, false);
        Runtime.getRuntime().addShutdownHook(new Thread(GamePerformanceObserver::flush, "knoxatlas-qa-observer-flush"));
    }

    private static synchronized void flush() {
        recording = false;
        if (reason.equals("recording")) reason = "shutdown";
        if (inFrame) observerFailures++;
        try {
            try (BufferedWriter writer = Files.newBufferedWriter(output.resolve("frames.csv"), StandardOpenOption.CREATE_NEW)) {
                writer.write("start_ns,interval_ns,wall_ns,cpu_ns,allocated_bytes,escaped_exception\n");
                for (int index = 0; index < size; index++) {
                    for (int column = 0; column < samples.length; column++) {
                        if (column != 0) writer.write(',');
                        writer.write(Long.toString(samples[column][index]));
                    }
                    writer.newLine();
                }
            }
            var heap = ManagementFactory.getMemoryMXBean().getHeapMemoryUsage();
            long gcCount = 0, gcMs = 0;
            for (var gc : ManagementFactory.getGarbageCollectorMXBeans()) {
                gcCount += gc.getCollectionCount();
                gcMs += gc.getCollectionTime();
            }
            String json = "{\"schemaVersion\":1,\"frames\":" + size + ",\"capacity\":" + samples[0].length
                    + ",\"runId\":\"" + runId + "\",\"configurationSha256\":\"" + configurationSha
                    + "\",\"runBindingSha256\":\"" + runBindingSha
                    + "\",\"agentSha256\":\"" + agentSha + "\",\"subject\":\"" + subject
                    + "\",\"framesSha256\":\"" + sha(Files.readAllBytes(output.resolve("frames.csv"))) + "\""
                    + ",\"observerFailures\":" + observerFailures + ",\"incompleteFrame\":" + inFrame
                    + ",\"transformed\":" + transformed + ",\"stopReason\":\"" + reason
                    + "\",\"originEpochMillis\":" + originEpochMillis + ",\"originNanos\":" + origin
                    + ",\"threadId\":" + (owner == null ? -1 : owner.threadId())
                    + ",\"gameJarSha256\":\"" + JAR_SHA + "\",\"originalClassSha256\":\"" + originalSha
                    + "\",\"observedClassSha256\":\"" + transformedSha + "\",\"heapUsedAtShutdownBytes\":" + heap.getUsed()
                    + ",\"heapCommittedAtShutdownBytes\":" + heap.getCommitted() + ",\"gcCountAtShutdown\":" + gcCount
                    + ",\"gcMillisAtShutdown\":" + gcMs + ",\"gpuPresentationMeasured\":false,\"individualAtlasJobsMeasured\":false}\n";
            Files.writeString(output.resolve("summary.json"), json, StandardOpenOption.CREATE_NEW);
        } catch (Exception failure) {
            System.err.println("KnoxAtlas QA observer flush failed " + failure);
        }
    }

    public static void main(String[] args) throws Exception {
        if (args.length == 2 && args[0].equals("verify-native")) {
            try (JarFile archive = new JarFile(args[1])) {
                byte[] bytes;
                try (var entry = archive.getInputStream(archive.getJarEntry("zombie/GameWindow.class"))) {
                    bytes = entry.readAllBytes();
                }
                byte[] changed = instrument(bytes);
                System.out.println("{\"originalSha256\":\"" + sha(bytes) + "\",\"observedSha256\":\"" + sha(changed)
                        + "\",\"verified\":true,\"gameStarted\":false}");
            }
            return;
        }
        if (args.length != 3 || !args[0].equals("calibrate")) throw new IllegalArgumentException("Expected calibrate fixture.class output or verify-native game.jar");
        byte[] changed = instrument(Files.readAllBytes(Path.of(args[1])));
        class FixtureLoader extends ClassLoader {
            Class<?> fixture() { return defineClass(null, changed, 0, changed.length); }
        }
        Class<?> fixture = new FixtureLoader().fixture();
        var step = fixture.getMethod("frameStep");
        var mode = fixture.getField("mode");
        configure(5_000, 60);
        for (int n = 0; n < 5_000; n++) step.invoke(null);
        configure(10_000, 60);
        long wholeCpuStart = CLOCK.getCurrentThreadCpuTime();
        long wholeAllocatedStart = CLOCK.getCurrentThreadAllocatedBytes();
        for (int n = 0; n < 10_000; n++) step.invoke(null);
        long wholeCpu = CLOCK.getCurrentThreadCpuTime() - wholeCpuStart;
        long wholeAllocated = CLOCK.getCurrentThreadAllocatedBytes() - wholeAllocatedStart;
        long[] empty = samples[3].clone();
        Arrays.sort(empty);
        configure(16, 60);
        mode.setInt(null, 1);
        step.invoke(null);
        if (samples[2][0] < 50_000_000 || samples[3][0] >= 25_000_000) throw new AssertionError("Sleep counted as CPU");
        mode.setInt(null, 2);
        step.invoke(null);
        if (samples[3][1] < 20_000_000) throw new AssertionError("Busy CPU work omitted");
        mode.setInt(null, 3);
        try { step.invoke(null); throw new AssertionError("Fixture failed to throw"); }
        catch (java.lang.reflect.InvocationTargetException expected) {
            if (!(expected.getCause() instanceof IllegalStateException)) throw expected;
        }
        if (samples[5][2] != 1 || inFrame) throw new AssertionError("Escaped exception was lost");
        mode.setInt(null, 4);
        step.invoke(null);
        if (samples[5][3] != 0) throw new AssertionError("Caught exception escaped");
        mode.setInt(null, 5);
        step.invoke(null);
        if (samples[4][4] < 1_048_576) throw new AssertionError("Allocation work omitted");
        mode.setInt(null, 1);
        Thread.currentThread().interrupt();
        try { step.invoke(null); throw new AssertionError("Interrupted sleep completed"); }
        catch (java.lang.reflect.InvocationTargetException expected) {
            if (!(expected.getCause() instanceof InterruptedException)) throw expected;
        }
        if (samples[5][5] != 1 || inFrame) throw new AssertionError("Cancellation was lost");
        Thread.interrupted();
        mode.setInt(null, 0);
        configure(2, 60);
        step.invoke(null); step.invoke(null); step.invoke(null);
        if (size != 2 || !reason.equals("capacity")) throw new AssertionError("Capacity did not bound recording");
        configure(2, 1);
        deadline = System.nanoTime() - 1;
        step.invoke(null);
        if (size != 0 || !reason.equals("deadline")) throw new AssertionError("Deadline did not bound recording");
        configure(2, 60);
        step.invoke(null); step.invoke(null); step.invoke(null);
        output = Path.of(args[2]);
        flush();
        if (!Files.exists(output.resolve("summary.json")) || Files.readAllLines(output.resolve("frames.csv")).size() != 3) {
            throw new AssertionError("Bounded capture was not flushed");
        }
        System.out.println("{\"emptyWindows\":10000,\"emptyCpuP50Ns\":" + empty[4999] + ",\"emptyCpuP95Ns\":" + empty[9499]
                + ",\"emptyCpuP99Ns\":" + empty[9899] + ",\"wholeCallCpuMeanUpperBoundNs\":" + (wholeCpu / 10_000.0)
                + ",\"wholeCallAllocatedMeanUpperBoundBytes\":" + (wholeAllocated / 10_000.0)
                + ",\"syntheticChecksPassed\":true,\"qualifiesGamePerformance\":false}");
    }
}
