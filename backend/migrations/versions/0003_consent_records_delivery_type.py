"""App 1.15, expand only: the full consent record on bowlers, delivery types, frame retention.

Every new column is nullable or has a server default, so 1.11 to 1.14 phones keep syncing. A bowler whose
consent predates 1.15 counts as consented for recording only, not for research (the labels export), until
the coach records the research purpose.

Revision ID: 0003
Revises: 0002
"""
from alembic import op
import sqlalchemy as sa

revision = '0003'
down_revision = '0002'
branch_labels = None
depends_on = None


def upgrade():
    with op.batch_alter_table('bowlers') as b:
        b.add_column(sa.Column('consent_by', sa.String(10), nullable=False, server_default='bowler'))
        b.add_column(sa.Column('guardian_name', sa.String(120), nullable=False, server_default=''))
        b.add_column(sa.Column('child_agrees', sa.Boolean(), nullable=True))
        b.add_column(sa.Column('consent_research', sa.Boolean(), nullable=False, server_default=sa.false()))
        b.add_column(sa.Column('consent_reviewed_at', sa.DateTime(timezone=True), nullable=True))
    with op.batch_alter_table('deliveries') as b:
        b.add_column(sa.Column('delivery_type', sa.String(40), nullable=True))
        b.add_column(sa.Column('frames_deleted_at', sa.DateTime(timezone=True), nullable=True))


def downgrade():
    with op.batch_alter_table('deliveries') as b:
        b.drop_column('frames_deleted_at')
        b.drop_column('delivery_type')
    with op.batch_alter_table('bowlers') as b:
        for c in ('consent_reviewed_at', 'consent_research', 'child_agrees', 'guardian_name', 'consent_by'):
            b.drop_column(c)
