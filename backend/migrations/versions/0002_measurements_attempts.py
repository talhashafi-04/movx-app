"""App 1.13, expand only: capture and provenance on deliveries, stored measurements, the attempt log.

Phones on 1.11 and 1.12 keep syncing: every new delivery column is nullable and the new tables are only
written by 1.13 phones. Old deliveries get their measurement when a 1.13 phone uploads them again, or
stay without one (the app computes it from the keypoints when it opens them).

Revision ID: 0002
Revises: 0001
"""
from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = '0002'
down_revision = '0001'
branch_labels = None
depends_on = None

JSON = sa.JSON().with_variant(postgresql.JSONB(), 'postgresql')


def upgrade():
    with op.batch_alter_table('deliveries') as b:
        b.add_column(sa.Column('capture_fps', sa.Float(), nullable=True))
        b.add_column(sa.Column('play_fps', sa.Float(), nullable=True))
        b.add_column(sa.Column('fps', sa.Float(), nullable=True))
        b.add_column(sa.Column('fps_assumed', sa.Boolean(), nullable=True))
        b.add_column(sa.Column('duration_ms', sa.Integer(), nullable=True))
        b.add_column(sa.Column('arm_visibility', sa.Float(), nullable=True))
        b.add_column(sa.Column('policy_version', sa.Integer(), nullable=True))
        b.add_column(sa.Column('models', JSON, nullable=True))
    op.create_table(
        'measurements',
        sa.Column('delivery_id', sa.String(64), sa.ForeignKey('deliveries.id', ondelete='CASCADE'), primary_key=True),
        sa.Column('method', sa.String(8), nullable=False),
        sa.Column('algorithm', sa.String(40), nullable=False),
        sa.Column('ah', sa.Integer(), nullable=False),
        sa.Column('br', sa.Integer(), nullable=False),
        sa.Column('value', sa.Float(), nullable=True),
        sa.Column('band_lo', sa.Float(), nullable=True),
        sa.Column('band_hi', sa.Float(), nullable=True),
        sa.Column('verdict', sa.String(16), nullable=False),
        sa.Column('pose_model', sa.String(120), nullable=False, server_default=''),
        sa.Column('data', JSON, nullable=False),
        sa.Column('updated_at', sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint("verdict in ('clear', 'lookCloser', 'cantTell')", name='ck_measurements_verdict'),
    )
    op.create_table(
        'attempts',
        sa.Column('id', sa.String(64), primary_key=True),
        sa.Column('coach_id', sa.String(36), sa.ForeignKey('users.id', ondelete='CASCADE'), nullable=False, index=True),
        sa.Column('bowler_id', sa.String(64), sa.ForeignKey('bowlers.id', ondelete='CASCADE'), nullable=True),
        sa.Column('created_at', sa.DateTime(timezone=True), nullable=False, index=True),
        sa.Column('code', sa.String(40), nullable=False, index=True),
        sa.Column('stage', sa.String(80), nullable=False, server_default=''),
        sa.Column('message', sa.Text(), nullable=False, server_default=''),
        sa.Column('detail', sa.Text(), nullable=False, server_default=''),
        sa.Column('pass2_model', sa.String(120), nullable=False, server_default=''),
        sa.Column('policy_version', sa.Integer(), nullable=True),
        sa.Column('app_version', sa.String(40), nullable=False, server_default=''),
    )


def downgrade():
    op.drop_table('attempts')
    op.drop_table('measurements')
    with op.batch_alter_table('deliveries') as b:
        for c in ('models', 'policy_version', 'arm_visibility', 'duration_ms', 'fps_assumed', 'fps', 'play_fps', 'capture_fps'):
            b.drop_column(c)
