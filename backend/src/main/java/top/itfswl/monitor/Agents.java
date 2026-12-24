package top.itfswl.monitor;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.http.HttpStatus;
import org.springframework.web.server.ResponseStatusException;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.util.*;

import static org.springframework.http.HttpStatus.*;

/** Mutations and incoming reports share the history lock. Only key digests reach disk. */
final class Agents {
    record Entry(String id, String name, String keyHash, String controlHash, String inviteHash, long expires,
                 String commandId, String commandState, long commandTime, String commandResult) {}
    record Invite(String id, String name, String code, long expires) {}
    record Registration(String id, String key, String controlKey) {}
    record Command(String id, String action) {}
    record CommandView(String id, String action, String state, long time, String result) {}
    private final Map<String,Entry> entries = new LinkedHashMap<>();
    private final Map<String,String> configured;
    private final ObjectMapper json;
    private final Path file;
    private final SecureRandom random = new SecureRandom();

    Agents(Path directory, ObjectMapper json, Map<String,String> configured) throws IOException {
        this.file = Files.createDirectories(directory).resolve("agents.json");
        this.json = json;
        this.configured = Map.copyOf(configured);
        if (Files.exists(file)) {
            for (Entry e : json.readValue(file.toFile(), Entry[].class)) {
                if (configured.containsKey(e.id) || entries.put(e.id, e) != null)
                    throw new IOException("重复的节点 ID");
            }
        }
    }

    Collection<Entry> all() { return List.copyOf(entries.values()); }

    private String token(int size) {
        byte[] bytes = new byte[size];
        random.nextBytes(bytes);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
    }

    private static String hash(String raw) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256")
                    .digest(raw.getBytes(StandardCharsets.UTF_8)));
        } catch (NoSuchAlgorithmException impossible) { throw new AssertionError(impossible); }
    }

    static boolean matches(String stored, String header) {
        return stored != null && header != null && header.startsWith("Bearer ")
                && MessageDigest.isEqual(stored.getBytes(StandardCharsets.US_ASCII),
                hash(header.substring(7)).getBytes(StandardCharsets.US_ASCII));
    }

    boolean accepts(String id, String header) {
        Entry e = entries.get(id);
        return e != null && matches(e.keyHash, header);
    }

    private Entry require(String id) {
        Entry entry = entries.get(id);
        if (entry == null) throw new ResponseStatusException(HttpStatus.NOT_FOUND);
        return entry;
    }

    private String name(String id, String raw) {
        String name = raw == null ? "" : raw.strip();
        if (name.isEmpty() || name.length() > 40 || name.chars().anyMatch(Character::isISOControl))
            throw new ResponseStatusException(BAD_REQUEST);
        if (configured.values().stream().anyMatch(name::equalsIgnoreCase) ||
                entries.values().stream().anyMatch(e -> !e.id.equals(id) && e.name.equalsIgnoreCase(name)))
            throw new ResponseStatusException(CONFLICT);
        return name;
    }

    Invite invite(String id, String raw, long now) throws IOException {
        Entry old = id == null ? null : require(id);
        String label = old == null ? name(null,raw) : old.name;
        String nodeId = old == null ? "n-" + UUID.randomUUID().toString().replace("-","").substring(0,20) : id;
        String code = nodeId + "." + token(18);
        long expires = now + 900_000;
        save(nodeId,new Entry(nodeId,label,old == null ? null : old.keyHash,
                old == null ? null : old.controlHash,hash(code),expires,
                old == null ? null : old.commandId, old == null ? null : old.commandState,
                old == null ? 0 : old.commandTime, old == null ? null : old.commandResult));
        return new Invite(nodeId,label,code,expires);
    }

    Registration pair(String header, long now) throws IOException {
        if (header == null || !header.startsWith("Bearer ") || !header.contains("."))
            throw new ResponseStatusException(FORBIDDEN);
        String id = header.substring(7,header.indexOf('.'));
        Entry e = entries.get(id);
        if (e == null || now >= e.expires || !matches(e.inviteHash,header))
            throw new ResponseStatusException(FORBIDDEN);
        String key = token(32), control = token(32);
        save(id,new Entry(id,e.name,hash(key),hash(control),null,0,
                null,null,0,null));
        return new Registration(id,key,control);
    }

    String rename(String id, String raw) throws IOException {
        Entry e = require(id);
        String name = name(id,raw);
        save(id,new Entry(id,name,e.keyHash,e.controlHash,e.inviteHash,e.expires,
                e.commandId,e.commandState,e.commandTime,e.commandResult));
        return name;
    }

    void remove(String id) throws IOException {
        require(id);
        save(id,null);
    }

    CommandView reboot(String id, String confirmName, long now) throws IOException {
        Entry e = require(id);
        if (e.keyHash == null || e.controlHash == null) throw new ResponseStatusException(CONFLICT);
        if (confirmName == null || !MessageDigest.isEqual(e.name.getBytes(StandardCharsets.UTF_8),
                confirmName.strip().getBytes(StandardCharsets.UTF_8))) throw new ResponseStatusException(BAD_REQUEST);
        if (e.commandTime > 0 && now-e.commandTime < 120_000 &&
                !Set.of("failed","expired").contains(e.commandState))
            throw new ResponseStatusException(TOO_MANY_REQUESTS, "该服务器两分钟内已有重启请求");
        String idempotency = UUID.randomUUID().toString();
        Entry next = new Entry(id,e.name,e.keyHash,e.controlHash,e.inviteHash,e.expires,
                idempotency,"queued",now,null);
        save(id,next);
        return view(next);
    }

    CommandView command(String id, long now) throws IOException {
        Entry e = require(id);
        if ("queued".equals(e.commandState) && now-e.commandTime > 120_000) {
            save(id,new Entry(id,e.name,e.keyHash,e.controlHash,e.inviteHash,e.expires,
                    e.commandId,"expired",e.commandTime,null));
            e = require(id);
        }
        return view(e);
    }

    Command next(String id, String header, long now) throws IOException {
        Entry e = require(id);
        if (!matches(e.controlHash,header)) throw new ResponseStatusException(FORBIDDEN);
        if (!"queued".equals(e.commandState)) return null;
        if (now-e.commandTime > 120_000) {
            save(id,new Entry(id,e.name,e.keyHash,e.controlHash,e.inviteHash,e.expires,
                    e.commandId,"expired",e.commandTime,null));
            return null;
        }
        save(id,new Entry(id,e.name,e.keyHash,e.controlHash,e.inviteHash,e.expires,
                e.commandId,"dispatched",e.commandTime,null));
        return new Command(e.commandId,"reboot");
    }

    void complete(String id, String commandId, String header, String result) throws IOException {
        Entry e = require(id);
        if (!matches(e.controlHash,header)) throw new ResponseStatusException(FORBIDDEN);
        if (!Objects.equals(e.commandId,commandId))
            throw new ResponseStatusException(CONFLICT);
        if (!"completed".equals(result) && !"failed".equals(result))
            throw new ResponseStatusException(BAD_REQUEST);
        if (result.equals(e.commandState) && result.equals(e.commandResult)) return;
        if (!"dispatched".equals(e.commandState)) throw new ResponseStatusException(CONFLICT);
        String normalized = result;
        save(id,new Entry(id,e.name,e.keyHash,e.controlHash,e.inviteHash,e.expires,
                e.commandId,normalized,e.commandTime,normalized));
    }

    private static CommandView view(Entry e) {
        return e.commandId == null ? null : new CommandView(e.commandId,"reboot",
                e.commandState,e.commandTime,e.commandResult);
    }

    private void save(String id, Entry entry) throws IOException {
        var next = new LinkedHashMap<>(entries);
        if (entry == null) next.remove(id); else next.put(id,entry);
        Path temp = Files.createTempFile(file.getParent(),"agents-", ".tmp");
        try {
            json.writeValue(temp.toFile(),next.values());
            Files.move(temp,file,StandardCopyOption.ATOMIC_MOVE,StandardCopyOption.REPLACE_EXISTING);
            entries.clear();
            entries.putAll(next);
        } finally { Files.deleteIfExists(temp); }
    }
}
