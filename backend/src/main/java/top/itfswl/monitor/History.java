package top.itfswl.monitor;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.nio.file.*;
import java.util.*;

class History {
    static final long DAY = 86_400_000L, HOUR = 3_600_000L;
    record Sample(String id, long time, Metrics metrics) {}
    record Event(long time, String name, String message, boolean warning) {}
    record Host(String id, String name, String state, long time, Metrics metrics, List<String> issues,
                boolean managed, boolean canReboot) {}
    record Point(long time, double cpu, double memory, double disk, Long rx, Long tx) {}
    record Snapshot(long now, List<Host> hosts, String selected, List<Point> points, List<Event> events) {}
    record HostState(String name, String state) {}
    record Summary(String state, Double cpu, Double memory, Double disk, List<String> issues, List<HostState> hosts) {}

    synchronized Summary summary(long now) {
        Host local = host("local", now);
        var m = local.metrics;
        var hosts = names.keySet().stream().map(id -> new HostState(names.get(id),host(id, now).state())).toList();
        if (m == null || local.state.equals("离线")) return new Summary(local.state, null, null, null, List.of(), hosts);
        return new Summary(local.state, m.cpu(), percent(m.memory(), m.memoryTotal()),
                percent(m.disk(), m.diskTotal()), local.issues, hosts);
    }
    private final ObjectMapper json;
    private final Path directory;
    private final Map<String,String> names;
    private final Set<String> managed = new HashSet<>();
    private final Set<String> controlled = new HashSet<>();
    private final Set<String> pending = new HashSet<>();
    private final Map<String,Long> activated = new HashMap<>();
    private final Map<String,Deque<Sample>> data = new LinkedHashMap<>();
    private final Map<String,String> states = new HashMap<>();
    private final Deque<Event> events = new ArrayDeque<>();
    private final long started;
    private long lastHour = -1;

    History(ObjectMapper json, Path directory, Map<String,String> names, long now) throws IOException {
        this(json, directory, names, now, List.of());
    }

    History(ObjectMapper json, Path directory, Map<String,String> names, long now, Collection<Agents.Entry> agents) throws IOException {
        this.json = json;
        this.directory = Files.createDirectories(directory);
        this.names = new LinkedHashMap<>(names);
        this.started = now;
        names.keySet().forEach(id -> data.put(id, new ArrayDeque<>()));
        agents.forEach(e -> {
            register(e.id(),e.name(),e.keyHash() == null);
            if(e.controlHash()!=null) controlled.add(e.id());
        });
        for (long h = (now - DAY) / HOUR; h <= now / HOUR; h++) {
            var path = file(h);
            if (!Files.exists(path)) continue;
            try (var reader = Files.newBufferedReader(path)) {
                String line;
                while ((line = reader.readLine()) != null) {
                    try {
                        Sample s = json.readValue(line, Sample.class);
                        if (data.containsKey(s.id) && s.time >= now - DAY && s.time <= now && s.metrics.valid()) {
                            var queue = data.get(s.id);
                            if (!queue.isEmpty() && s.time - queue.getLast().time > 20000)
                                change(s.id, queue.getLast().time + 20000, "离线");
                            queue.add(s);
                            update(s.id, s.time);
                        }
                    } catch (com.fasterxml.jackson.core.JsonProcessingException e) {
                        // A write interrupted by shutdown must not prevent startup.
                        System.err.println("跳过不完整的采样记录 " + path);
                    }
                }
            }
        }
        trim(now);
    }

    synchronized boolean contains(String id) { return names.containsKey(id); }

    synchronized boolean canReboot(String id, long now) {
        if (!names.containsKey(id) || !managed.contains(id) || !controlled.contains(id)) return false;
        Host current = host(id,now);
        return current.metrics != null && ("正常".equals(current.state) || "告警".equals(current.state));
    }

    synchronized void rebootEvent(String id,long now) {
        events.addFirst(new Event(now,names.get(id),"重启请求已发送",false));
        while(events.size()>200) events.removeLast();
    }

    synchronized void register(String id, String name, boolean waiting) {
        names.put(id,name);
        data.computeIfAbsent(id, k -> new ArrayDeque<>());
        managed.add(id);
        if (waiting) pending.add(id);
    }

    synchronized void activate(String id, long now) {
        pending.remove(id);
        activated.put(id,now);
        controlled.add(id);
    }

    synchronized void remove(String id) {
        names.remove(id);
        managed.remove(id);
        controlled.remove(id);
        pending.remove(id);
        activated.remove(id);
        data.remove(id);
        states.remove(id);
    }

    private Path file(long hour) { return directory.resolve(hour + ".jsonl"); }

    private void trim(long now) throws IOException {
        for (var q : data.values()) while (!q.isEmpty() && q.getFirst().time < now - DAY) q.removeFirst();
        while (!events.isEmpty() && events.getLast().time < now - DAY) events.removeLast();
        if (lastHour == now / HOUR) return;
        try (var files = Files.newDirectoryStream(directory, "*.jsonl")) {
            for (var path : files) {
                var name = path.getFileName().toString();
                if (name.matches("[0-9]{1,12}\\.jsonl") && Long.parseLong(name.split("\\.")[0]) < (now - DAY) / HOUR)
                    Files.deleteIfExists(path);
            }
        }
        lastHour = now / HOUR;
    }

    synchronized boolean add(String id, long now, Metrics metrics) throws IOException {
        if (!metrics.valid()) throw new IllegalArgumentException("指标不合法");
        var queue = data.get(id);
        if (!queue.isEmpty() && now - queue.getLast().time < 4000) return false;
        Sample sample = new Sample(id, now, metrics);
        Files.writeString(file(now / HOUR), json.writeValueAsString(sample) + "\n",
                StandardOpenOption.CREATE, StandardOpenOption.APPEND);
        queue.add(sample);
        while (!queue.isEmpty() && queue.getFirst().time < now - DAY) queue.removeFirst();
        update(id,now);
        return true;
    }

    synchronized void tick(long now) throws IOException {
        trim(now);
        for (var id : names.keySet()) update(id, now);
    }

    private static double percent(long used, long total) { return Math.round(1000d * used / total) / 10d; }

    private Host host(String id, long now) {
        var last = data.get(id).peekLast();
        var m = last == null ? null : last.metrics;
        List<String> issues = new ArrayList<>();
        String state;
        if (pending.contains(id)) state = "待接入";
        else if (last == null && now - activated.getOrDefault(id,started) < 20000) state = "等待采样";
        else if (last == null || now - last.time > 20000) state = "离线";
        else {
            if (m.cpu() >= 90) issues.add("CPU");
            if (percent(m.memory(), m.memoryTotal()) >= 90) issues.add("内存");
            if (percent(m.disk(), m.diskTotal()) >= 90) issues.add("磁盘");
            state = issues.isEmpty() ? "正常" : "告警";
        }
        return new Host(id, names.get(id), state, last == null ? 0 : last.time, m, issues,
                managed.contains(id), controlled.contains(id));
    }

    private void update(String id, long now) {
        Host h = host(id, now);
        if (!pending.contains(id) && !h.state.equals("等待采样")) change(id, now, h.issues.isEmpty() ? h.state : String.join("、", h.issues) + "使用率达到 90%");
    }

    private void change(String id, long now, String next) {
        String prev = states.put(id, next);
        if (next.equals(prev)) return;
        boolean warning = !next.equals("正常");
        events.addFirst(new Event(now, names.get(id), warning ? next : prev == null ? "开始监控" : "恢复正常", warning));
        while (events.size() > 200) events.removeLast();
    }

    synchronized Snapshot snapshot(String id, int minutes, long now) {
        var hosts = names.keySet().stream().map(key -> host(key, now)).toList();
        long from = now - minutes * 60000L;
        long step = Math.max(5000, minutes * 60000L / 240);
        Map<Long,Point> series = new LinkedHashMap<>();
        for (Sample s : data.get(id)) {
            if (s.time < from) continue;
            var m = s.metrics;
            series.put(s.time / step, new Point(s.time, m.cpu(), percent(m.memory(), m.memoryTotal()),
                    percent(m.disk(), m.diskTotal()), m.rx(), m.tx()));
        }
        return new Snapshot(now, hosts, id, List.copyOf(series.values()), List.copyOf(events));
    }
}
