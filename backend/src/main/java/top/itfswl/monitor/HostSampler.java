package top.itfswl.monitor;

import com.sun.management.OperatingSystemMXBean;
import java.io.File;
import java.io.IOException;
import java.lang.management.ManagementFactory;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;

record Metrics(String os, String arch, int cores, long uptime, double cpu, long memory, long memoryTotal,
               long disk, long diskTotal, Long rx, Long tx) {
    boolean valid() {
        return os != null && os.length() <= 40 && arch != null && arch.length() <= 32 && cores > 0
            && uptime >= 0 && cpu >= 0 && cpu <= 100 && memoryTotal > 0 && memory >= 0 && memory <= memoryTotal
            && diskTotal > 0 && disk >= 0 && disk <= diskTotal && (rx == null || rx >= 0) && (tx == null || tx >= 0);
    }
}

class HostSampler {
    private final OperatingSystemMXBean os = (OperatingSystemMXBean) ManagementFactory.getOperatingSystemMXBean();
    private final boolean linux = os.getName().equals("Linux");
    private final File root = new File("/");
    private long[] previous;
    private long previousTime;
    private final long macBoot;

    HostSampler() throws IOException {
        os.getCpuLoad();
        if (linux) macBoot = 0;
        else if (os.getName().equals("Mac OS X")) {
            var m = Pattern.compile("sec = (\\d+)").matcher(command("/usr/sbin/sysctl", "-n", "kern.boottime"));
            if (!m.find()) throw new IOException("无法读取开机时间");
            macBoot = Long.parseLong(m.group(1));
        } else throw new IOException("请使用 Linux 或 macOS");
    }

    Metrics read() throws IOException {
        long uptime = linux ? (long) Double.parseDouble(Files.readString(Path.of("/proc/uptime")).split(" ")[0])
                : System.currentTimeMillis() / 1000 - macBoot;
        long total = os.getTotalMemorySize(), free = os.getFreeMemorySize();
        if (linux) {
            for (String line : Files.readAllLines(Path.of("/proc/meminfo"))) {
                if (line.startsWith("MemTotal:")) total = kb(line);
                if (line.startsWith("MemAvailable:")) free = kb(line);
            }
        } else {
            String vm = command("/usr/bin/vm_stat");
            var page = Pattern.compile("page size of (\\d+)").matcher(vm);
            var reclaimable = Pattern.compile("(?m)^(?:Pages free|File-backed pages):\\s+(\\d+)").matcher(vm);
            if (page.find()) {
                long count = 0;
                while (reclaimable.find()) count += Long.parseLong(reclaimable.group(1));
                if (count > 0) free = Math.min(total, count * Long.parseLong(page.group(1)));
            }
        }
        Long rx = null, tx = null;
        long now = System.nanoTime();
        try {
            long[] counters = linux ? linuxCounters(Files.readString(Path.of("/proc/net/dev")))
                    : macCounters(command("/usr/sbin/netstat", "-ibn"));
            if (previous != null && counters != null && now > previousTime) {
                double seconds = (now - previousTime) / 1e9;
                if (counters[0] >= previous[0]) rx = Math.round((counters[0] - previous[0]) / seconds);
                if (counters[1] >= previous[1]) tx = Math.round((counters[1] - previous[1]) / seconds);
            }
            previous = counters;
            previousTime = now;
        } catch (IOException | NumberFormatException e) {
            previous = null;
        }
        double cpu = os.getCpuLoad();
        if (cpu < 0) throw new IOException("无法读取 CPU");
        return new Metrics(os.getName(), os.getArch(), os.getAvailableProcessors(), uptime,
                Math.round(cpu * 1000) / 10d, total - free, total,
                root.getTotalSpace() - root.getFreeSpace(), root.getTotalSpace(), rx, tx);
    }

    private static long kb(String line) { return Long.parseLong(line.split("\\s+")[1]) * 1024; }

    static long[] linuxCounters(String source) {
        long[] sum = null;
        for (String line : source.split("\n")) {
            String[] pair = line.trim().split(":", 2);
            if (pair.length != 2 || pair[0].matches("lo|docker.*|br-.*|veth.*|virbr.*")) continue;
            String[] parts = pair[1].trim().split("\\s+");
            if (parts.length < 9) continue;
            if (sum == null) sum = new long[2];
            sum[0] += Long.parseLong(parts[0]);
            sum[1] += Long.parseLong(parts[8]);
        }
        return sum;
    }

    private static long[] macCounters(String source) {
        long[] sum = null;
        for (String line : source.split("\n")) {
            String[] p = line.trim().split("\\s+");
            if (p.length < 10 || !p[0].matches("en[0-9]+") || !p[2].startsWith("<Link#")) continue;
            if (sum == null) sum = new long[2];
            sum[0] += Long.parseLong(p[p.length - 5]);
            sum[1] += Long.parseLong(p[p.length - 2]);
        }
        return sum;
    }

    private static String command(String... args) throws IOException {
        Process p = new ProcessBuilder(args).start();
        try {
            String output = new String(p.getInputStream().readAllBytes());
            if (!p.waitFor(2, TimeUnit.SECONDS) || p.exitValue() != 0) throw new IOException(args[0]);
            return output;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IOException(e);
        } finally { p.destroy(); }
    }
}
