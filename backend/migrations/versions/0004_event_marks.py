"""App 1.16, expand only: every AH and BR mark in its own table (A16).

The model's frames, each coach correction and each admin label become rows of event_marks, so a correction
no longer overwrites the one before it. The deliveries columns (ah, br, corrected_*, label_*) stay and are
still written, so 1.11 to 1.15 phones and the admin screens keep working; the contract revision drops them.

Revision ID: 0004
Revises: 0003
"""
from alembic import op
import sqlalchemy as sa

revision = '0004'
down_revision = '0003'
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        'event_marks',
        sa.Column('id', sa.Integer(), primary_key=True, autoincrement=True),
        sa.Column('delivery_id', sa.String(64), sa.ForeignKey('deliveries.id', ondelete='CASCADE'), nullable=False),
        sa.Column('event', sa.String(2), nullable=False),
        sa.Column('source', sa.String(8), nullable=False),
        sa.Column('frame', sa.Integer(), nullable=True),
        sa.Column('by', sa.String(36), sa.ForeignKey('users.id', ondelete='SET NULL'), nullable=True),
        sa.Column('at', sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index('ix_event_marks_delivery_id', 'event_marks', ['delivery_id'])
    # Backfill: the model's pick, then the coach's correction, then the admin's label, in that order.
    for event in ('ah', 'br'):
        op.execute(f"insert into event_marks (delivery_id, event, source, frame, by, at) "
                   f"select id, '{event}', 'model', {event}, null, created_at from deliveries")
        op.execute(f"insert into event_marks (delivery_id, event, source, frame, by, at) "
                   f"select id, '{event}', 'coach', corrected_{event}, coach_id, updated_at from deliveries "
                   f"where corrected_{event} is not null")
        op.execute(f"insert into event_marks (delivery_id, event, source, frame, by, at) "
                   f"select id, '{event}', 'admin', label_{event}, reviewed_by, reviewed_at from deliveries "
                   f"where label_{event} is not null and reviewed_at is not null")


def downgrade():
    op.drop_index('ix_event_marks_delivery_id', 'event_marks')
    op.drop_table('event_marks')
