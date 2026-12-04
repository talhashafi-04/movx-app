"""App 1.17, expand only: tombstones, so a delta pull (?updatedSince=) also learns what was deleted.

When a coach removes a bowler (consent withdrawn) on one phone, the coach's other phones delete that
bowler's deliveries and frames too (A6, FR-M10-04 on a second device). Rows older than the longest
time a phone can go without a full pull can be pruned; nothing prunes them yet.

Revision ID: 0007
Revises: 0006
"""
from alembic import op
import sqlalchemy as sa

revision = '0007'
down_revision = '0006'
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        'deleted_rows',
        sa.Column('id', sa.Integer(), primary_key=True, autoincrement=True),
        sa.Column('table_name', sa.String(16), nullable=False),
        sa.Column('row_id', sa.String(64), nullable=False),
        sa.Column('coach_id', sa.String(36), sa.ForeignKey('users.id', ondelete='CASCADE'), nullable=False),
        sa.Column('deleted_at', sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index('ix_deleted_rows_coach_deleted', 'deleted_rows', ['coach_id', 'deleted_at'])


def downgrade():
    op.drop_index('ix_deleted_rows_coach_deleted', 'deleted_rows')
    op.drop_table('deleted_rows')
