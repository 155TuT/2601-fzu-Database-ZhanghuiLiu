-- 按专题统计每项资源在指定时段内的首次完成人数。
-- resource_award 的原主键继续保证每名学员对同一资源领取一次积分。
CREATE INDEX ix_resource_award_by_time
    ON course_learning.resource_award (resource_id, awarded_at);
