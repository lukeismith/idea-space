package snapshot

import (
	"strings"
	"testing"
)

func milestone(id string, complete ...bool) Milestone {
	m := Milestone{ID: id, Title: "M " + id}
	for i, c := range complete {
		m.Steps = append(m.Steps, Step{ID: id + "-s" + string(rune('a'+i)), Title: "step", IsComplete: c})
	}
	return m
}

func snap(milestones ...Milestone) Snapshot {
	return Snapshot{ProjectID: "p1", Title: "Project", UpdatedAt: "2026-07-12T00:00:00Z", Milestones: milestones}
}

func TestNewlyCompletedFirstSnapshotIsSilent(t *testing.T) {
	if got := NewlyCompleted(nil, snap(milestone("m1", true, true))); len(got) != 0 {
		t.Fatalf("first snapshot produced %d notifications, want 0", len(got))
	}
}

func TestNewlyCompletedDetectsTransition(t *testing.T) {
	prev := snap(milestone("m1", true, false), milestone("m2", false))
	curr := snap(milestone("m1", true, true), milestone("m2", false))
	got := NewlyCompleted(&prev, curr)
	if len(got) != 1 || got[0].ID != "m1" {
		t.Fatalf("got %v, want [m1]", got)
	}
}

func TestNewlyCompletedIgnoresAlreadyComplete(t *testing.T) {
	prev := snap(milestone("m1", true, true))
	curr := snap(milestone("m1", true, true))
	if got := NewlyCompleted(&prev, curr); len(got) != 0 {
		t.Fatalf("unchanged complete milestone notified: %v", got)
	}
}

func TestNewlyCompletedCountsNewMilestoneArrivingComplete(t *testing.T) {
	prev := snap(milestone("m1", true, true))
	curr := snap(milestone("m1", true, true), milestone("m2", true))
	got := NewlyCompleted(&prev, curr)
	if len(got) != 1 || got[0].ID != "m2" {
		t.Fatalf("got %v, want [m2]", got)
	}
}

func TestNewlyCompletedIgnoresEmptyMilestones(t *testing.T) {
	prev := snap()
	curr := snap(Milestone{ID: "m1", Title: "no steps"})
	if got := NewlyCompleted(&prev, curr); len(got) != 0 {
		t.Fatalf("zero-step milestone counted as complete: %v", got)
	}
}

func TestValidateLimits(t *testing.T) {
	long := strings.Repeat("a", MaxTitleChars+1)

	if err := Validate(snap(milestone("m1", true))); err != nil {
		t.Fatalf("valid snapshot rejected: %v", err)
	}

	tooMany := make([]Milestone, MaxMilestones+1)
	for i := range tooMany {
		tooMany[i] = milestone(string(rune('a' + i)))
	}
	if err := Validate(snap(tooMany...)); err == nil {
		t.Fatal("6 milestones accepted")
	}

	wide := Milestone{ID: "m1", Title: "wide"}
	for i := 0; i <= MaxStepsPerMilestone; i++ {
		wide.Steps = append(wide.Steps, Step{ID: "s", Title: "step"})
	}
	if err := Validate(snap(wide)); err == nil {
		t.Fatal("16 steps accepted")
	}

	s := snap(milestone("m1"))
	s.Title = long
	if err := Validate(s); err == nil {
		t.Fatal("201-char title accepted")
	}

	s = snap(Milestone{ID: "m1", Title: long})
	if err := Validate(s); err == nil {
		t.Fatal("201-char milestone title accepted")
	}

	s = snap(milestone("m1"))
	s.ProjectID = ""
	if err := Validate(s); err == nil {
		t.Fatal("missing projectID accepted")
	}
}
