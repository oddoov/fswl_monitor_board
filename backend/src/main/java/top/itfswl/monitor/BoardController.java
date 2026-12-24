package top.itfswl.monitor;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import java.io.IOException;
import java.net.URI;
import java.net.http.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.time.Duration;
import java.util.*;

@RestController
@RequestMapping("/api")
class BoardController {
    private final Map<String,String> keys = new HashMap<>();
    private final History history;
    private final Agents registry;
    private final HostSampler sampler;
    private final ObjectMapper json;
    private final HttpClient client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(2)).build();
    private final URI permissions;
    private final boolean preview;

    BoardController(ObjectMapper json, @Value("${monitor.data}") String data, @Value("${monitor.name}") String name,
                    @Value("${monitor.auth-base}") String base, @Value("${monitor.agents}") String agents,
                    @Value("${monitor.preview}") boolean preview, @Value("${server.address}") String address) throws IOException {
        this.json = json;
        this.preview = preview;
        if (preview && !"127.0.0.1".equals(address)) throw new IllegalArgumentException("预览仅限本机");
        permissions = URI.create(base + "/api/auth/permissions");
        if (!"127.0.0.1".equals(permissions.getHost())) throw new IllegalArgumentException("7dg 鉴权仅限本机");
        sampler = new HostSampler();
        Map<String,String> names = new LinkedHashMap<>();
        names.put("local", name);
        if (!agents.isBlank()) {
            for (String entry : agents.split(",")) {
                String[] p = entry.split(":", 3);
                if (p.length != 3 || !p[0].matches("[a-z0-9-]{1,32}") || names.containsKey(p[0])
                    || p[1].isBlank() || p[2].length() < 32 || keys.containsValue(p[2]))
                    throw new IllegalArgumentException("请检查上报节点配置");
                names.put(p[0], p[1]);
                keys.put(p[0], p[2]);
            }
        }
        registry = new Agents(Path.of(data),json,names);
        history = new History(json, Path.of(data), names, System.currentTimeMillis(),registry.all());
    }

    @Scheduled(fixedDelay = 5000, initialDelay = 1000)
    void collect() throws IOException {
        long now = System.currentTimeMillis();
        history.tick(now);
        history.add("local", now, sampler.read());
    }

    private void authorize(String header) {
        if (preview) return;
        if (header == null || !header.startsWith("Bearer ") || header.length() < 8)
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED);
        try {
            var req = HttpRequest.newBuilder(permissions).timeout(Duration.ofSeconds(3))
                    .header("Authorization", header).GET().build();
            var res = client.send(req, HttpResponse.BodyHandlers.ofString());
            if (res.statusCode() == 401 || res.statusCode() == 403) throw new ResponseStatusException(HttpStatus.UNAUTHORIZED);
            if (res.statusCode() != 200) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            if (!"ADMIN".equals(json.readTree(res.body()).path("role").asText()))
                throw new ResponseStatusException(HttpStatus.FORBIDDEN);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        } catch (IOException e) { throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE); }
    }

    @GetMapping("/summary")
    ResponseEntity<History.Summary> summary(@RequestHeader(value="Authorization", required=false) String header) {
        authorize(header);
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(history.summary(System.currentTimeMillis()));
    }

    @GetMapping("/status")
    ResponseEntity<History.Snapshot> status(@RequestHeader(value="Authorization", required=false) String header,
                                           @RequestParam(defaultValue="local") String id,
                                           @RequestParam(defaultValue="15") int minutes) {
        authorize(header);
        if (!Set.of(15, 60, 360, 1440).contains(minutes))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
        synchronized (history) {
            if (!history.contains(id)) throw new ResponseStatusException(HttpStatus.NOT_FOUND);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(history.snapshot(id, minutes, System.currentTimeMillis()));
        }
    }

    record Label(String name) {}

    @PostMapping("/agents")
    ResponseEntity<Agents.Invite> create(@RequestHeader(value="Authorization", required=false) String header,
                                         @RequestBody Label body) throws IOException {
        authorize(header);
        synchronized (history) {
            var invite = registry.invite(null,body.name(),System.currentTimeMillis());
            history.register(invite.id(),invite.name(),true);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invite);
        }
    }

    @PostMapping("/agents/{id}/invite")
    ResponseEntity<Agents.Invite> invite(@RequestHeader(value="Authorization", required=false) String header,
                                         @PathVariable String id) throws IOException {
        authorize(header);
        synchronized (history) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(registry.invite(id,null,System.currentTimeMillis()));
        }
    }

    @PostMapping("/pair")
    ResponseEntity<Agents.Registration> pair(@RequestHeader(value="Authorization", required=false) String header) throws IOException {
        synchronized (history) {
            long now = System.currentTimeMillis();
            var registration = registry.pair(header, now);
            history.activate(registration.id(),now);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(registration);
        }
    }

    @PutMapping("/agents/{id}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void rename(@RequestHeader(value="Authorization", required=false) String header,
                @PathVariable String id, @RequestBody Label body) throws IOException {
        authorize(header);
        synchronized (history) {
            history.register(id,registry.rename(id,body.name()),false);
        }
    }

    @DeleteMapping("/agents/{id}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void remove(@RequestHeader(value="Authorization", required=false) String header, @PathVariable String id) throws IOException {
        authorize(header);
        synchronized (history) {
            registry.remove(id);
            history.remove(id);
        }
    }

    record RebootConfirmation(String confirmName) {}
    record CommandResult(String result) {}

    @PostMapping("/agents/{id}/reboot")
    ResponseEntity<Agents.CommandView> reboot(@RequestHeader(value="Authorization", required=false) String header,
                                               @PathVariable String id,
                                               @RequestBody RebootConfirmation confirmation) throws IOException {
        authorize(header);
        synchronized (history) {
            long now = System.currentTimeMillis();
            if (!history.canReboot(id,now)) throw new ResponseStatusException(HttpStatus.CONFLICT,"服务器当前离线或未接入，无法重启");
            var job=registry.reboot(id,confirmation.confirmName(),now);
            history.rebootEvent(id,now);
            return ResponseEntity.accepted().cacheControl(CacheControl.noStore()).body(job);
        }
    }

    @GetMapping("/agents/{id}/command")
    ResponseEntity<Agents.CommandView> commandStatus(@RequestHeader(value="Authorization", required=false) String header,
                                                       @PathVariable String id) throws IOException {
        authorize(header);
        synchronized(history) {
            var command=registry.command(id,System.currentTimeMillis());
            if(command==null) throw new ResponseStatusException(HttpStatus.NOT_FOUND);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(command);
        }
    }

    @GetMapping("/control/{id}/command")
    ResponseEntity<Agents.Command> nextCommand(@PathVariable String id,
                                                 @RequestHeader(value="Authorization", required=false) String header) throws IOException {
        synchronized(history) {
            var command=registry.next(id,header,System.currentTimeMillis());
            if(command==null) return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(command);
        }
    }

    @PostMapping("/control/{id}/command/{commandId}/complete")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void completeCommand(@PathVariable String id, @PathVariable String commandId,
                         @RequestHeader(value="Authorization", required=false) String header,
                         @RequestBody CommandResult result) throws IOException {
        synchronized(history) {
            registry.complete(id,commandId,header,result.result());
        }
    }

    @PostMapping("/report/{id}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void report(@PathVariable String id, @RequestHeader(value="Authorization", required=false) String header,
                @RequestBody Metrics metrics) throws IOException {
        String key = keys.get(id);
        synchronized (history) {
            boolean allowed = key == null ? registry.accepts(id,header) :
                    header != null && MessageDigest.isEqual(("Bearer " + key).getBytes(StandardCharsets.UTF_8),
                    header.getBytes(StandardCharsets.UTF_8));
            if (!allowed) throw new ResponseStatusException(HttpStatus.FORBIDDEN);
            if (!metrics.valid()) throw new ResponseStatusException(HttpStatus.BAD_REQUEST);
            if (!history.add(id, System.currentTimeMillis(), metrics)) throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS);
        }
    }
}
