package top.itfswl.monitor;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.web.server.ResponseStatusException;
import java.nio.file.*;
import java.util.Map;
import static org.junit.jupiter.api.Assertions.*;

class AgentsTest {
    @TempDir Path dir;
    private final Map<String,String> base = Map.of("local","香港主机","remote","旧节点");
    private final ObjectMapper json = new ObjectMapper();
    long now = 1_800_000_000_000L;

    @Test void lifetimeAndRevocation() throws Exception {
        Agents nodes = new Agents(dir,json,base);
        var first = nodes.invite(null,"上海",now);
        var second = nodes.invite(null,"广州",now);
        assertThrows(ResponseStatusException.class, () -> nodes.invite(null," 上海 ",now));
        assertThrows(ResponseStatusException.class, () -> nodes.invite(null,"旧节点",now));
        assertThrows(ResponseStatusException.class, () -> nodes.remove("local"));
        assertThrows(ResponseStatusException.class, () -> nodes.pair("Bearer "+first.code(), first.expires()));
        var renewed = nodes.invite(first.id(),null,now);
        assertThrows(ResponseStatusException.class, () -> nodes.pair("Bearer "+first.code(),now));
        var result = nodes.pair("Bearer "+renewed.code(),now);
        String header = "Bearer "+result.key();
        assertTrue(nodes.accepts(first.id(),header));
        assertFalse(nodes.accepts(second.id(),header));
        assertFalse(nodes.accepts(first.id(),"Bearer "+renewed.code()));
        assertThrows(ResponseStatusException.class, () -> nodes.pair("Bearer "+renewed.code(),now));
        nodes.rename(first.id(),"华东");
        String disk = Files.readString(dir.resolve("agents.json"));
        assertFalse(disk.contains(result.key()));
        assertFalse(disk.contains(second.code()));
        var restarted = new Agents(dir,json,base);
        assertTrue(restarted.accepts(first.id(),header));
        var rotate = restarted.invite(first.id(),null,now);
        assertEquals("华东",rotate.name());
        assertTrue(restarted.accepts(first.id(),header));
        var newKey = restarted.pair("Bearer "+rotate.code(),now);
        assertFalse(restarted.accepts(first.id(),header));
        assertTrue(restarted.accepts(first.id(),"Bearer "+newKey.key()));
        restarted.remove(first.id());
        assertFalse(new Agents(dir,json,base).accepts(first.id(),"Bearer "+newKey.key()));
    }

    @Test void pendingNodesAndHistory() throws Exception {
        var nodes = new Agents(dir,json,base);
        var invitation=nodes.invite(null,"南京",now);
        var history=new History(json,dir,base,now,nodes.all());
        history.tick(now+60000);
        var pending=history.snapshot(invitation.id(),15,now+60000);
        assertEquals("待接入",pending.hosts().stream().filter(History.Host::managed).findFirst().orElseThrow().state());
        assertFalse(pending.events().stream().anyMatch(e -> e.name().equals("南京")));
        nodes.pair("Bearer "+invitation.code(),now+60000);
        history.activate(invitation.id(),now+60000);
        history.add(invitation.id(),now+65000,new Metrics("Windows","AMD64",4,42,33,50,100,60,100,42L,11L));
        var restored = new History(json,dir,base,now+66000,new Agents(dir,json,base).all());
        assertEquals(1,restored.snapshot(invitation.id(),15,now+66000).points().size());
        assertEquals("正常",restored.summary(now+66000).hosts().stream().filter(h -> h.name().equals("南京")).findFirst().orElseThrow().state());
        assertEquals("离线",restored.summary(now+90000).hosts().stream().filter(h -> h.name().equals("南京")).findFirst().orElseThrow().state());
        restored.remove(invitation.id());
        assertFalse(restored.contains(invitation.id()));
    }

    @Test void rebootIsOneShotAndUsesASeparateKey() throws Exception {
        var nodes=new Agents(dir,json,base);
        var invitation=nodes.invite(null,"线上服务",now);
        var credentials=nodes.pair("Bearer "+invitation.code(),now);
        var secondInvite=nodes.invite(null,"另一台主机",now);
        var second=nodes.pair("Bearer "+secondInvite.code(),now);
        String report="Bearer "+credentials.key(), control="Bearer "+credentials.controlKey();
        assertTrue(nodes.accepts(credentials.id(),report));
        assertFalse(nodes.accepts(credentials.id(),control));
        assertThrows(ResponseStatusException.class,()->nodes.next(credentials.id(),report,now));
        assertThrows(ResponseStatusException.class,()->nodes.next(second.id(),control,now));
        assertThrows(ResponseStatusException.class,()->nodes.complete(second.id(),"0".repeat(36),control,"completed"));

        assertThrows(ResponseStatusException.class,()->nodes.reboot(credentials.id(),"其他主机",now));
        var command=nodes.reboot(credentials.id(),"线上服务",now);
        assertEquals("queued",command.state());
        var claimed=nodes.next(credentials.id(),control,now+5000);
        assertEquals(command.id(),claimed.id());
        assertEquals("reboot",claimed.action());
        assertNull(nodes.next(credentials.id(),control,now+8000));
        assertEquals("dispatched",nodes.command(credentials.id(),now+9000).state());
        assertThrows(ResponseStatusException.class,()->nodes.reboot(credentials.id(),"线上服务",now+10000));
        assertThrows(ResponseStatusException.class,()->nodes.complete(credentials.id(),command.id(),report,"completed"));
        assertThrows(ResponseStatusException.class,()->nodes.complete(credentials.id(),command.id(),"Bearer "+invitation.code(),"completed"));
        assertThrows(ResponseStatusException.class,()->nodes.complete(credentials.id(),command.id(),control,"echo hacked"));
        nodes.complete(credentials.id(),command.id(),control,"completed");
        assertEquals("completed",nodes.command(credentials.id(),now+15000).state());
        assertEquals("completed",nodes.command(credentials.id(),now+15000).result());
        assertDoesNotThrow(()->nodes.complete(credentials.id(),command.id(),control,"completed"));
        assertThrows(ResponseStatusException.class,()->nodes.complete(credentials.id(),command.id(),control,"failed"));
        assertThrows(ResponseStatusException.class,()->nodes.reboot(credentials.id(),"线上服务",now+30000));

        var rotated=nodes.invite(credentials.id(),null,now+130000);
        assertTrue(nodes.accepts(credentials.id(),report));
        assertNull(nodes.next(credentials.id(),control,now+130000));
        var replacement=nodes.pair("Bearer "+rotated.code(),now+130001);
        assertFalse(nodes.accepts(credentials.id(),report));
        assertFalse(nodes.accepts(credentials.id(),control));
        assertTrue(nodes.accepts(credentials.id(),"Bearer "+replacement.key()));
    }

    @Test void queuedRebootExpiresWithoutAClaim() throws Exception {
        var nodes=new Agents(dir,json,base);
        var invite=nodes.invite(null,"边缘节点",now);
        var pair=nodes.pair("Bearer "+invite.code(),now);
        var queued=nodes.reboot(pair.id(),"边缘节点",now);
        assertNull(nodes.next(pair.id(),"Bearer "+pair.controlKey(),now+120001));
        assertEquals("expired",nodes.command(pair.id(),now+120002).state());
        var retry=nodes.reboot(pair.id(),"边缘节点",now+120003);
        assertNotEquals(queued.id(),retry.id());
    }

    @Test void onlyAnOnlinePairedHostCanBeRestarted() throws Exception {
        var nodes=new Agents(dir,json,base);
        var invite=nodes.invite(null,"可重启节点",now);
        var history=new History(json,dir,base,now,nodes.all());
        assertFalse(history.canReboot(invite.id(),now));
        var credentials=nodes.pair("Bearer "+invite.code(),now+1000);
        history.activate(invite.id(),now+1000);
        history.add(invite.id(),now+1000,new Metrics("Linux","x86_64",4,100,55,50,100,60,100,1L,2L));
        assertTrue(history.canReboot(invite.id(),now+2000));
        assertFalse(history.canReboot("local",now+2000));
        assertFalse(history.canReboot("missing",now+2000));
        assertFalse(history.canReboot(invite.id(),now+22000));
    }
}
