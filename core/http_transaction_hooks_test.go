//go:build !cgo && !android

package core

import (
	"encoding/json"
	"net"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gofrs/uuid/v5"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

type httpTransactionNotifyTracker struct {
	statistic.Tracker
	info atomic.Pointer[statistic.TrackerInfo]
}

func (tracker *httpTransactionNotifyTracker) ID() string {
	return tracker.info.Load().UUID.String()
}

func (tracker *httpTransactionNotifyTracker) Info() *statistic.TrackerInfo {
	return tracker.info.Load()
}

func TestHTTPTransactionResponseNotifyDoesNotReannounceRequest(t *testing.T) {
	previousStore := currentHTTPTransactions
	currentHTTPTransactions = newHTTPTransactionStore()
	t.Cleanup(func() { currentHTTPTransactions = previousStore })
	id := uuid.Must(uuid.NewV4())
	session := "notify-" + id.String()
	configureTransactionStore(t, currentHTTPTransactions, session,
		minimumHTTPTransactionMaxEntries, minimumHTTPTransactionRetentionSeconds)

	local, listener := net.Pipe()
	previousConn := swapConn(local)
	t.Cleanup(func() {
		swapConn(previousConn)
		_ = local.Close()
		_ = listener.Close()
	})
	if err := listener.SetReadDeadline(time.Now().Add(3 * time.Second)); err != nil {
		t.Fatal(err)
	}

	started := time.Now()
	tracker := &httpTransactionNotifyTracker{}
	tracker.info.Store(transactionTrackerInfo(id, session, started, nil))
	statistic.DefaultManager.Join(tracker)
	t.Cleanup(func() {
		statistic.DefaultManager.Leave(tracker)
		currentRequestTraffic.mu.Lock()
		delete(currentRequestTraffic.requests, tracker.ID())
		currentRequestTraffic.mu.Unlock()
	})
	currentRequestTraffic.mu.Lock()
	watched := currentRequestTraffic.requests[tracker.ID()]
	currentRequestTraffic.mu.Unlock()
	if watched == nil {
		t.Fatal("the first request was not registered for traffic reports")
	}

	tracker.info.Store(transactionTrackerInfo(id, session, started, &C.HTTPResponseObservation{
		Version:         "HTTP/1.1",
		StatusCode:      204,
		HeadersComplete: true,
		ObservedBytes:   96,
	}))
	statistic.DefaultRequestNotify(tracker)
	currentRequestTraffic.mu.Lock()
	sameWatch := currentRequestTraffic.requests[tracker.ID()] == watched
	currentRequestTraffic.mu.Unlock()
	if !sameWatch {
		t.Error("the response replaced the first request's traffic watch")
	}

	// A marker in the same bulk queue proves all earlier callback events arrived.
	marker := "notify-complete-" + id.String()
	if !sendMessage(LogMessage, marker) {
		t.Fatal("could not queue the callback event marker")
	}
	requestCount := 0
	var transactions []HTTPTransaction
	complete := false
	for !complete {
		data, err := readFrame(listener)
		if err != nil {
			t.Fatalf("read callback events: %v", err)
		}
		var batch struct {
			Arguments []struct {
				Type MessageType     `json:"type"`
				Data json.RawMessage `json:"data"`
			} `json:"arguments"`
		}
		if err := json.Unmarshal(data, &batch); err != nil {
			t.Fatalf("decode callback events: %v", err)
		}
		for _, message := range batch.Arguments {
			switch message.Type {
			case RequestMessage:
				var request struct {
					ID string `json:"id"`
				}
				if err := json.Unmarshal(message.Data, &request); err != nil {
					t.Fatal(err)
				}
				if request.ID == id.String() {
					requestCount++
				}
			case HTTPTransactionMessage:
				var transaction HTTPTransaction
				if err := json.Unmarshal(message.Data, &transaction); err != nil {
					t.Fatal(err)
				}
				if transaction.SessionID == session {
					transactions = append(transactions, transaction)
				}
			case LogMessage:
				var value string
				if json.Unmarshal(message.Data, &value) == nil && value == marker {
					complete = true
				}
			}
		}
	}
	if requestCount != 1 {
		t.Errorf("request announcements = %d, want 1", requestCount)
	}
	if len(transactions) != 2 {
		t.Fatalf("transaction updates = %d, want request and response", len(transactions))
	}
	request, response := transactions[0], transactions[1]
	if request.ConnectionID != id.String() || request.Request == nil || request.Response != nil {
		t.Errorf("first transaction update = %#v", request)
	}
	if response.ID != request.ID || response.ConnectionID != request.ConnectionID ||
		response.Response == nil || response.Response.StatusCode != 204 ||
		!response.Complete || response.Revision <= request.Revision {
		t.Errorf("response did not complete the same transaction: %#v", response)
	}
	snapshot := currentHTTPTransactions.snapshot(time.Now())
	if snapshot.Status.EntryCount != 1 || len(snapshot.Transactions) != 1 ||
		snapshot.Transactions[0].ID != request.ID {
		t.Errorf("retained transactions after response = %#v", snapshot)
	}
}
