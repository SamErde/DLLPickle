using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

public sealed class UpdateFixtureHandler : HttpMessageHandler {
    public static string Gallery;
    public static string GitHub;
    public static readonly List<Uri> Requests = new();
    public static bool Cancelled;
    public static int Writes;
    private sealed class DripContent : HttpContent {
        protected override bool TryComputeLength(out long length) { length = 0; return false; }
        protected override async Task SerializeToStreamAsync(System.IO.Stream stream, TransportContext context) {
            for (int i = 0; i < 48; i++) {
                stream.WriteByte(32);
                Interlocked.Increment(ref Writes);
                await Task.Delay(250);
            }
        }
    }
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) {
        var uri = request.RequestUri;
        Requests.Add(uri);
        string body = uri.Host switch {
            "www.powershellgallery.com" => Gallery,
            "api.github.com" => GitHub,
            _ => throw new InvalidOperationException("Unexpected URI")
        };
        if (body == null) throw new HttpRequestException("Offline");
        if (body == "stall") {
            token.Register(() => Cancelled = true);
            return new TaskCompletionSource<HttpResponseMessage>().Task;
        }
        return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) {
            Content = body == "drip" ? new DripContent() : new StringContent(body)
        });
    }
}
