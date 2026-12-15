package core

import (
	"fmt"
	"net"
	"net/netip"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gofrs/uuid/v5"
	"github.com/metacubex/mihomo/common/atomic"
	N "github.com/metacubex/mihomo/common/net"
	"github.com/metacubex/mihomo/component/observer"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

func transactionTrackerInfo(
	id uuid.UUID,
	session string,
	started time.Time,
	response *C.HTTPResponseObservation,
) *statistic.TrackerInfo {
	return &statistic.TrackerInfo{
		UUID: id,
		Metadata: &C.Metadata{
			NetWork:     C.TCP,
			Type:        C.TUN,
			SrcIP:       netip.MustParseAddr("10.0.0.2"),
			DstIP:       netip.MustParseAddr("203.0.113.10"),
			SrcPort:     43120,
			DstPort:     8080,
			Host:        "fallback.example",
			Process:     "sample",
			ProcessPath: "/usr/bin/sample",
			Uid:         1000,
			RemoteDst:   "203.0.113.10:8080",
		},
		UploadTotal:   atomic.NewInt64(123),
		DownloadTotal: atomic.NewInt64(456),
		Start:         started,
		Chain:         C.Chain{"Proxy A", "DIRECT"},
		ProviderChain: C.Chain{"Provider A"},
		Rule:          "DomainSuffix",
		RulePayload:   "example.com",
		Observation: &C.ProtocolObservation{
			SessionID:     session,
			Kind:          "http1",
			ObservedBytes: 184,
			HTTP: &C.HTTPObservation{
				Method:          "GET",
				Target:          "/v1/items",
				Version:         "HTTP/1.1",
				Host:            "api.example.com",
				HeaderNames:     []string{"accept", "host", "user-agent"},
				HeadersComplete: true,
			},
			HTTPResponse: response,
		},
	}
}

func configureTransactionStore(t *testing.T, store *httpTransactionStore, session string, maxEntries, retention int) {
	t.Helper()
	_, err := store.configure(HTTPTransactionCaptureParams{
		Enabled:          true,
		SessionID:        session,
		MaxEntries:       maxEntries,
		RetentionSeconds: retention,
	}, time.Unix(1_800_000_000, 0))
	if err != nil {
		t.Fatalf("configure: %v", err)
	}
	t.Cleanup(func() { observer.Configure(false, "") })
}

func TestHTTPTransactionCaptureConfigFailsClosed(t *testing.T) {
	store := newHTTPTransactionStore()
	for _, params := range []HTTPTransactionCaptureParams{
		{Enabled: true, SessionID: ""},
		{Enabled: true, SessionID: "bad\nsession"},
		{Enabled: true, SessionID: strings.Repeat("a", maximumHTTPTransactionSessionIDBytes+1)},
		{Enabled: true, SessionID: "session", MaxEntries: minimumHTTPTransactionMaxEntries - 1},
		{Enabled: true, SessionID: "session", RetentionSeconds: minimumHTTPTransactionRetentionSeconds - 1},
	} {
		if _, err := store.configure(params, time.Now()); err == nil {
			t.Fatalf("configuration unexpectedly accepted: %#v", params)
		}
	}
	if store.enabled || observer.Enabled() {
		t.Fatal("an invalid configuration enabled capture")
	}
}

func TestHTTPTransactionStorePublishesRequestAndResponseMetadata(t *testing.T) {
	store := newHTTPTransactionStore()
	configureTransactionStore(
		t,
		store,
		"session-a",
		minimumHTTPTransactionMaxEntries,
		minimumHTTPTransactionRetentionSeconds,
	)
	started := time.Unix(1_800_000_000, 0).UTC()
	id := uuid.Must(uuid.NewV4())

	request := store.ingest(
		transactionTrackerInfo(id, "session-a", started, nil),
		started.Add(8*time.Millisecond),
	)
	if request == nil || request.Request == nil || request.Response != nil {
		t.Fatalf("request transaction = %#v", request)
	}
	if request.Authority != "api.example.com:8080" || request.Request.Path != "/v1/items" {
		t.Fatalf("request routing metadata = %#v", request)
	}
	if request.Privacy.QueryCaptured || request.Privacy.HeaderValuesCaptured ||
		request.Privacy.RequestBodyCaptured || request.Privacy.ResponseBodyCaptured ||
		request.Privacy.DecryptedTLSCaptured {
		t.Fatalf("privacy contract was widened: %#v", request.Privacy)
	}

	response := &C.HTTPResponseObservation{
		Version:                   "HTTP/1.1",
		StatusCode:                204,
		HeaderNames:               []string{"cache-control", "date"},
		HeadersComplete:           true,
		ObservedBytes:             96,
		ObservedAfterMilliseconds: 37,
	}
	completed := store.ingest(
		transactionTrackerInfo(id, "session-a", started, response),
		started.Add(40*time.Millisecond),
	)
	if completed == nil || completed.Response == nil || !completed.Complete {
		t.Fatalf("completed transaction = %#v", completed)
	}
	if completed.Response.StatusCode != 204 || completed.Timings.TotalMilliseconds != 37 {
		t.Fatalf("response metadata = %#v", completed)
	}
	if completed.Timings.RequestHeadersMilliseconds != request.Timings.RequestHeadersMilliseconds {
		t.Fatalf(
			"request timing changed after response: %d -> %d",
			request.Timings.RequestHeadersMilliseconds,
			completed.Timings.RequestHeadersMilliseconds,
		)
	}
	if completed.Revision <= request.Revision {
		t.Fatalf("revision did not advance: %d -> %d", request.Revision, completed.Revision)
	}

	snapshot := store.snapshot(started.Add(41 * time.Millisecond))
	if snapshot.Status.EntryCount != 1 || len(snapshot.Transactions) != 1 {
		t.Fatalf("snapshot = %#v", snapshot)
	}
	if snapshot.Transactions[0].Response.StatusCode != 204 {
		t.Fatalf("snapshot response = %#v", snapshot.Transactions[0].Response)
	}
}

func TestHTTPTransactionStoreBoundsAndExpiresEntries(t *testing.T) {
	store := newHTTPTransactionStore()
	configureTransactionStore(
		t,
		store,
		"bounded",
		minimumHTTPTransactionMaxEntries,
		minimumHTTPTransactionRetentionSeconds,
	)
	base := time.Unix(1_800_000_000, 0).UTC()
	for index := 0; index < minimumHTTPTransactionMaxEntries+5; index++ {
		id := uuid.Must(uuid.NewV4())
		entry := store.ingest(
			transactionTrackerInfo(id, "bounded", base, nil),
			base.Add(time.Duration(index)*time.Millisecond),
		)
		if entry == nil {
			t.Fatalf("entry %d was dropped before the bound", index)
		}
	}
	snapshot := store.snapshot(base.Add(time.Second))
	if got := len(snapshot.Transactions); got != minimumHTTPTransactionMaxEntries {
		t.Fatalf("bounded entries = %d", got)
	}
	if snapshot.Status.Evicted != 5 {
		t.Fatalf("evicted = %d", snapshot.Status.Evicted)
	}

	expired := store.snapshot(base.Add((minimumHTTPTransactionRetentionSeconds + 2) * time.Second))
	if len(expired.Transactions) != 0 || expired.Status.EntryCount != 0 {
		t.Fatalf("expired snapshot = %#v", expired)
	}
}

func TestHTTPTransactionLateResponseCannotRestoreDiscardedRequest(t *testing.T) {
	for _, reason := range []string{"cleared", "expired", "evicted"} {
		t.Run(reason, func(t *testing.T) {
			store := newHTTPTransactionStore()
			configureTransactionStore(t, store, "capture", minimumHTTPTransactionMaxEntries, minimumHTTPTransactionRetentionSeconds)
			start := time.Unix(1_800_000_000, 0).UTC()
			id := uuid.Must(uuid.NewV4())
			if store.ingest(transactionTrackerInfo(id, "capture", start, nil), start) == nil {
				t.Fatal("initial request missing")
			}

			now := start.Add(time.Second)
			switch reason {
			case "cleared":
				store.clear()
			case "expired":
				now = start.Add(store.retention)
			case "evicted":
				for range minimumHTTPTransactionMaxEntries {
					other := transactionTrackerInfo(uuid.Must(uuid.NewV4()), "capture", start, nil)
					store.ingest(other, start)
				}
			}
			before := store.snapshot(now)
			response := &C.HTTPResponseObservation{Version: "HTTP/1.1", StatusCode: 204, HeadersComplete: true}
			if entry := store.ingest(transactionTrackerInfo(id, "capture", start, response), now); entry != nil {
				t.Fatalf("late response restored %s transaction: %+v", reason, entry)
			}
			after := store.snapshot(now)
			if after.Status != before.Status {
				t.Fatalf("late response changed capture status: %+v -> %+v", before.Status, after.Status)
			}
			for _, entry := range after.Transactions {
				if entry.ID == id.String() {
					t.Fatal("discarded request still present")
				}
			}
		})
	}
}

func TestHTTPTransactionStoreRejectsStaleSessionsAndDisablesObserver(t *testing.T) {
	store := newHTTPTransactionStore()
	configureTransactionStore(
		t,
		store,
		"current",
		minimumHTTPTransactionMaxEntries,
		minimumHTTPTransactionRetentionSeconds,
	)
	base := time.Unix(1_800_000_000, 0).UTC()
	if entry := store.ingest(
		transactionTrackerInfo(uuid.Must(uuid.NewV4()), "stale", base, nil),
		base,
	); entry != nil {
		t.Fatalf("stale session was accepted: %#v", entry)
	}
	currentID := uuid.Must(uuid.NewV4())
	if entry := store.ingest(
		transactionTrackerInfo(currentID, "current", base, nil),
		base,
	); entry == nil {
		t.Fatal("current session entry was rejected")
	}
	status := store.disable()
	if status.Enabled || status.SessionID != "current" || observer.Enabled() {
		t.Fatalf("capture remained active or lost its review session: %#v", status)
	}
	snapshot := store.snapshot(base)
	if len(snapshot.Transactions) != 1 || snapshot.Transactions[0].ID != currentID.String() {
		t.Fatalf("stopped capture lost review data: %#v", snapshot)
	}
	if entry := store.ingest(
		transactionTrackerInfo(uuid.Must(uuid.NewV4()), "current", base, nil),
		base,
	); entry != nil {
		t.Fatalf("disabled store accepted an entry: %#v", entry)
	}
}

func TestHTTPTransactionConcurrentTransitionsKeepCaptureUsable(t *testing.T) {
	previousProcs := runtime.GOMAXPROCS(2)
	t.Cleanup(func() { runtime.GOMAXPROCS(previousProcs) })
	store := newHTTPTransactionStore()
	t.Cleanup(func() { store.disable() })

	client, peer := net.Pipe()
	conn := N.NewBufferedConn(client)
	t.Cleanup(func() {
		_ = conn.Close()
		_ = peer.Close()
	})
	payload := []byte("GET /health?secret=omitted HTTP/1.1\r\nHost: api.example.com\r\n\r\n")
	written := make(chan error, 1)
	go func() {
		_, err := peer.Write(payload)
		written <- err
	}()
	if _, err := conn.Peek(len(payload)); err != nil {
		t.Fatal(err)
	}
	if err := <-written; err != nil {
		t.Fatal(err)
	}

	now := time.Unix(1_800_000_000, 0)
	for round := 0; round < 2000; round++ {
		start := make(chan struct{})
		var transitions sync.WaitGroup
		for worker := 0; worker < 12; worker++ {
			transitions.Add(1)
			go func(worker int) {
				defer transitions.Done()
				<-start
				if worker%3 == 0 {
					store.disable()
					return
				}
				_, err := store.configure(HTTPTransactionCaptureParams{
					Enabled:   worker%3 == 1,
					SessionID: fmt.Sprintf("%s-%d-%d", strings.Repeat("s", 100), round, worker),
				}, now)
				if err != nil {
					t.Errorf("configure: %v", err)
				}
			}(worker)
		}
		close(start)
		transitions.Wait()

		status := store.snapshot(now).Status
		session, prepared := observer.PrepareTCP(conn)
		if prepared != status.Enabled {
			t.Fatalf("round %d: capture enabled=%v, a new connection can be observed=%v", round, status.Enabled, prepared)
		}
		if !prepared {
			continue
		}
		observation := observer.ObserveBufferedTCP(conn, session)
		if observation == nil || observation.HTTP == nil {
			t.Fatalf("round %d: enabled capture cannot observe the buffered request", round)
		}
		info := transactionTrackerInfo(uuid.Must(uuid.NewV4()), session, now, nil)
		info.Observation = observation
		if entry := store.ingest(info, now); entry == nil || entry.SessionID != status.SessionID {
			t.Fatalf("round %d: reported session %q cannot retain its observed request %q", round, status.SessionID, session)
		}
	}
}

func TestHTTPTransactionAuthorityFormatsIPv6(t *testing.T) {
	if got := formatHTTPTransactionAuthority("2001:db8::1", 8443, "https"); got != "[2001:db8::1]:8443" {
		t.Fatalf("authority = %q", got)
	}
	if got := formatHTTPTransactionAuthority("example.com", 443, "https"); got != "example.com" {
		t.Fatalf("default authority = %q", got)
	}
}

func TestHTTPTransactionMethodsAreRegistered(t *testing.T) {
	for _, method := range []CoreMethod{
		configureHTTPTransactionCaptureMethod,
		getHTTPTransactionsMethod,
		clearHTTPTransactionsMethod,
	} {
		if _, exists := methodHandlers[method]; !exists {
			t.Fatalf("method %s is not registered", method)
		}
	}
}
