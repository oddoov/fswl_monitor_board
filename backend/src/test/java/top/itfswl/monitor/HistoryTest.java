package top.itfswl.monitor;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.nio.file.*;
import java.util.Map;
import static org.junit.jupiter.api.Assertions.*;

class HistoryTest {
    @TempDir Path dir;
    final long now = 1_800_000_000_000L;
    History create(long at) throws Exception {
        return new History(new ObjectMapper(),dir,Map.of("local","香港","other","其他"),at);
    }
    Metrics sample(double cpu) {
        return new Metrics("Linux","arm64",4,600,cpu,50,100,60,100,1L,2L);
    }
    @Test void countersAndInput() {
        assertArrayEquals(new long[]{100,360},HostSampler.linuxCounters(
            "lo: 100 0 0 0 0 0 0 0 70\n eth0: 99 0 0 0 0 0 0 0 350\n ens1: 1 0 0 0 0 0 0 0 10\n veth13: 5 0 0 0 0 0 0 0 20"));
        assertFalse(sample(Double.NaN).valid());
        assertFalse(sample(101).valid());
    }
    @Test void lifecycle() throws Exception {
        var h = create(now);
        assertEquals("等待采样",h.summary(now).state());
        assertTrue(h.add("local",now,sample(50)));
        assertFalse(h.add("local",now+100,sample(99)));
        assertEquals(50,h.summary(now).cpu());
        h.add("local",now+5000,sample(90));
        assertEquals("告警",h.summary(now+5000).state());
        h.tick(now+26000);
        assertEquals("离线",h.summary(now+26000).state());
        assertNull(h.summary(now+26000).cpu());
        h.add("local",now+28000,sample(40));
        assertEquals("正常",h.summary(now+28000).state());
        var restored = create(now+30000).snapshot("local",15,now+30000);
        assertEquals("恢复正常",restored.events().get(0).message());
        assertEquals(3,restored.points().size());
    }
    @Test void retentionAndResolution() throws Exception {
        var h = create(now);
        for(int i=0;i<800;i++) h.add("local",now+i*5000,sample(30));
        assertTrue(h.snapshot("local",60,now+4000000).points().size()<=241);
        assertTrue(h.snapshot("other",15,now+4000000).points().isEmpty());
        h.tick(now+History.DAY+3*History.HOUR);
        assertTrue(h.snapshot("local",1440,now+History.DAY+3*History.HOUR).points().isEmpty());
        try(var files=Files.list(dir)){ assertEquals(0,files.count()); }
    }
}
