package top.itfswl.monitor;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.scheduling.annotation.EnableScheduling;

import java.net.URI;
import java.net.http.*;
import java.time.Duration;

@SpringBootApplication
@EnableScheduling
public class Monitor {
    public static void main(String[] args) throws Exception {
        if (System.getenv("AGENT_URL") != null) runAgent();
        else SpringApplication.run(Monitor.class, args);
    }

    // Agent mode only pushes this host's samples. No web listener or remote commands.
    private static void runAgent() throws Exception {
        URI url = URI.create(System.getenv("AGENT_URL"));
        String key = System.getenv("AGENT_KEY");
        if (!"https".equals(url.getScheme()) || key == null || key.length() < 32)
            throw new IllegalArgumentException("AGENT_URL 必须是 HTTPS，AGENT_KEY 至少 32 位");
        var client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(3)).build();
        var json = new ObjectMapper();
        var sampler = new HostSampler();
        while (true) {
            Thread.sleep(5000);
            try {
                var request = HttpRequest.newBuilder(url).timeout(Duration.ofSeconds(4))
                        .header("Authorization", "Bearer " + key).header("Content-Type", "application/json")
                        .POST(HttpRequest.BodyPublishers.ofByteArray(json.writeValueAsBytes(sampler.read()))).build();
                int status = client.send(request, HttpResponse.BodyHandlers.discarding()).statusCode();
                if (status != 204) System.err.println("上报失败 HTTP " + status);
            } catch (java.io.IOException e) { System.err.println("采集或上报失败 " + e.getClass().getSimpleName()); }
        }
    }
}
