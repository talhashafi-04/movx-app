"""App 1.16, expand only: row versions for conflict checks, delta sync, and keypoints in their own table.

- bowlers, sessions and deliveries get a version (starting at 1) that every write bumps. A 1.16 phone sends
  the version it last saw as If-Match and gets 409 when another phone changed the row first (A17, FR-M11-05).
  Older phones send no If-Match and keep last-write-wins.
- updated_at is indexed for ?updatedSince= delta pulls (FR-M11-08).
- The window keypoints move to delivery_keypoints, so delivery lists stop reading them (A12). The old column
  becomes nullable and stays until the contract revision.

Revision ID: 0006
Revises: 0005
"""
from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = '0006'
down_revision = '0005'
branch_labels = None
depends_on = None

JSON = sa.JSON().with_variant(postgresql.JSONB(), 'postgresql')
TABLES = ('bowlers', 'sessions', 'deliveries')


def upgrade():
    for t in TABLES:
        with op.batch_alter_table(t) as b:
            b.add_column(sa.Column('version', sa.Integer(), nullable=False, server_default='1'))
        op.create_index(f'ix_{t}_updated_at', t, ['updated_at'])
    op.create_table(
        'delivery_keypoints',
        sa.Column('delivery_id', sa.String(64), sa.ForeignKey('deliveries.id', ondelete='CASCADE'), primary_key=True),
        sa.Column('keypoints', JSON, nullable=False),
    )
    op.execute("insert into delivery_keypoints (delivery_id, keypoints) "
               "select id, keypoints from deliveries where keypoints is not null")
    with op.batch_alter_table('deliveries') as b:
        b.alter_column('keypoints', existing_type=JSON, nullable=True)


def downgrade():
    op.execute("update deliveries set keypoints = (select k.keypoints from delivery_keypoints k "
               "where k.delivery_id = deliveries.id) where keypoints is null")
    with op.batch_alter_table('deliveries') as b:
        b.alter_column('keypoints', existing_type=JSON, nullable=False)
    op.drop_table('delivery_keypoints')
    for t in TABLES:
        op.drop_index(f'ix_{t}_updated_at', t)
        with op.batch_alter_table(t) as b:
            b.drop_column('version')
