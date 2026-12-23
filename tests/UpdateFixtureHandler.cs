using System;
using System.Collections.Concurrent;
using System.Collections.ObjectModel;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

namespace DLLPickle.Tests
{
    public sealed class UpdateFixtureState
    {
        private readonly ConcurrentQueue<Uri> requests = new();
        private int cancelled;
        private int writes;

        public string Gallery { get; set; }
        public string GitHub { get; set; }
        public ReadOnlyCollection<Uri> Requests => Array.AsReadOnly(requests.ToArray());
        public bool Cancelled => Volatile.Read(ref cancelled) != 0;
        public int Writes => Volatile.Read(ref writes);

        internal void RecordRequest(Uri uri) => requests.Enqueue(uri);
        internal void RecordCancellation() => Interlocked.Exchange(ref cancelled, 1);
        internal void RecordWrite() => Interlocked.Increment(ref writes);
    }

    public sealed class UpdateFixtureHandler : HttpMessageHandler
    {
        private readonly UpdateFixtureState state;

        public UpdateFixtureHandler(UpdateFixtureState state)
        {
            this.state = state ?? throw new ArgumentNullException(nameof(state));
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var uri = request.RequestUri;
            state.RecordRequest(uri);
            string body = uri.Host switch
            {
                "www.powershellgallery.com" => state.Gallery,
                "api.github.com" => state.GitHub,
                _ => throw new InvalidOperationException("Unexpected URI")
            };
            if (body == null)
            {
                throw new HttpRequestException("Offline");
            }
            if (body == "stall")
            {
                cancellationToken.Register(state.RecordCancellation);
                return StallAsync();
            }
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = body == "drip" ? new DripContent(state, cancellationToken) : new StringContent(body)
            });
        }

        private static async Task<HttpResponseMessage> StallAsync()
        {
            // Ignore cancellation beyond the test's ten-second limit, but bound a broken caller.
            await Task.Delay(TimeSpan.FromSeconds(12), CancellationToken.None).ConfigureAwait(false);
            return new HttpResponseMessage(HttpStatusCode.RequestTimeout);
        }

        private sealed class DripContent : HttpContent
        {
            private readonly UpdateFixtureState state;
            private readonly CancellationToken cancellationToken;

            internal DripContent(UpdateFixtureState state, CancellationToken cancellationToken)
            {
                this.state = state;
                this.cancellationToken = cancellationToken;
            }

            protected override bool TryComputeLength(out long length)
            {
                length = 0;
                return false;
            }

            protected override async Task SerializeToStreamAsync(System.IO.Stream stream, TransportContext context)
            {
                for (int i = 0; i < 48; i++)
                {
                    stream.WriteByte(32);
                    state.RecordWrite();
                    await Task.Delay(250, cancellationToken).ConfigureAwait(false);
                }
            }
        }
    }
}
