package snapshot

import (
	"errors"
	"fmt"
	"unicode/utf8"
)

const (
	MaxMilestones        = 5
	MaxStepsPerMilestone = 15
	MaxTitleChars        = 200
	MaxBodyBytes         = 64 * 1024
)

type Step struct {
	ID          string `json:"id"`
	Title       string `json:"title"`
	IsComplete  bool   `json:"isComplete"`
	CompletedAt string `json:"completedAt,omitempty"`
}

type Milestone struct {
	ID    string `json:"id"`
	Title string `json:"title"`
	Steps []Step `json:"steps"`
}

type Snapshot struct {
	ProjectID  string      `json:"projectID"`
	Title      string      `json:"title"`
	UpdatedAt  string      `json:"updatedAt"`
	Milestones []Milestone `json:"milestones"`
}

func Validate(s Snapshot) error {
	if s.ProjectID == "" {
		return errors.New("projectID is required")
	}
	if utf8.RuneCountInString(s.Title) > MaxTitleChars {
		return fmt.Errorf("title exceeds %d characters", MaxTitleChars)
	}
	if len(s.Milestones) > MaxMilestones {
		return fmt.Errorf("at most %d milestones allowed", MaxMilestones)
	}
	for _, m := range s.Milestones {
		if m.ID == "" {
			return errors.New("milestone id is required")
		}
		if utf8.RuneCountInString(m.Title) > MaxTitleChars {
			return fmt.Errorf("milestone title exceeds %d characters", MaxTitleChars)
		}
		if len(m.Steps) > MaxStepsPerMilestone {
			return fmt.Errorf("at most %d steps per milestone allowed", MaxStepsPerMilestone)
		}
		for _, st := range m.Steps {
			if st.ID == "" {
				return errors.New("step id is required")
			}
			if utf8.RuneCountInString(st.Title) > MaxTitleChars {
				return fmt.Errorf("step title exceeds %d characters", MaxTitleChars)
			}
		}
	}
	return nil
}

func (m Milestone) AllComplete() bool {
	if len(m.Steps) == 0 {
		return false
	}
	for _, s := range m.Steps {
		if !s.IsComplete {
			return false
		}
	}
	return true
}

// NewlyCompleted returns milestones that are all-complete in curr but were
// not all-complete in prev. The first snapshot (prev == nil) never notifies:
// sharing an existing project must not replay history at the buddy.
func NewlyCompleted(prev *Snapshot, curr Snapshot) []Milestone {
	if prev == nil {
		return nil
	}
	prevComplete := make(map[string]bool, len(prev.Milestones))
	for _, m := range prev.Milestones {
		prevComplete[m.ID] = m.AllComplete()
	}
	var out []Milestone
	for _, m := range curr.Milestones {
		if m.AllComplete() && !prevComplete[m.ID] {
			out = append(out, m)
		}
	}
	return out
}
