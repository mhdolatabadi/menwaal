package store

import (
	"context"
	"strconv"
)

type SearchPage struct {
	Tasks   []Task `json:"tasks"`
	HasMore bool   `json:"has_more"`
}

func (s *Store) SearchTasks(ctx context.Context, owner string, input SearchOptions) (SearchPage, error) {
	predicate, args, err := compileSearch(input.Query, input.Today)
	if err != nil || input.Offset < 0 || input.Offset > 100000 || input.Limit < 0 || input.Limit > 200 {
		return SearchPage{}, ErrInvalidSearch
	}
	order := "due_date NULLS LAST, due_at NULLS LAST, priority, id"
	switch input.Sort {
	case "", "due":
	case "priority":
		order = "priority, due_date NULLS LAST, id"
	case "title":
		order = normalizedSQL("title") + ", id"
	case "project":
		order = "project_id, sort_order, id"
	default:
		return SearchPage{}, ErrInvalidSearch
	}
	limit := input.Limit
	if limit == 0 {
		limit = 100
	}
	args = append([]any{owner}, args...)
	args = append(args, input.ShowCompleted, limit+1, input.Offset)
	n := len(args)
	query := `SELECT ` + taskColumns + ` FROM tasks WHERE owner_id=$1 AND $2::date IS NOT NULL
		AND deleted_at IS NULL AND ($` + intString(n-2) + ` OR completed_at IS NULL)
		AND project_id IN (SELECT id FROM projects WHERE owner_id=$1 AND kind='project' AND NOT is_archived)
		AND (` + predicate + `) ORDER BY ` + order + ` LIMIT $` + intString(n-1) + ` OFFSET $` + intString(n)
	rows, err := s.pool.Query(ctx, query, args...)
	if err != nil {
		return SearchPage{}, err
	}
	defer rows.Close()
	page := SearchPage{Tasks: []Task{}}
	for rows.Next() {
		task, err := scanTask(rows)
		if err != nil {
			return SearchPage{}, err
		}
		page.Tasks = append(page.Tasks, task)
	}
	if err := rows.Err(); err != nil {
		return SearchPage{}, err
	}
	if len(page.Tasks) > limit {
		page.HasMore = true
		page.Tasks = page.Tasks[:limit]
	}
	return page, nil
}

func intString(value int) string {
	return strconv.Itoa(value)
}
